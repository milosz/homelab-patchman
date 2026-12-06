.DEFAULT_GOAL := help
PATCHMAN_ENV_FILE ?= .env

ifneq ($(filter-out help init test,$(or $(MAKECMDGOALS),$(.DEFAULT_GOAL))),)
ifeq ($(wildcard $(PATCHMAN_ENV_FILE)),)
$(error Missing $(PATCHMAN_ENV_FILE). Run make init to create the local .env)
endif

ifeq ($(origin PATCHMAN_VERSION),undefined)
PATCHMAN_VERSION := $(shell sed -nE 's/^PATCHMAN_VERSION=([a-zA-Z0-9_.-]+)$$/\1/p' "$(PATCHMAN_ENV_FILE)" | tail -n 1)
endif
ifeq ($(strip $(PATCHMAN_VERSION)),)
$(error Set PATCHMAN_VERSION=tag in $(PATCHMAN_ENV_FILE) without spaces or quotes, or pass it to make)
endif
export PATCHMAN_VERSION
endif

BASE_IMAGE ?= $(shell sed -n 's/^ARG BASE_IMAGE=//p' docker/Dockerfile)
ifneq ($(findstring @,$(BASE_IMAGE)),)
BASE_IMAGE_DIGEST ?= $(word 2,$(subst @, ,$(BASE_IMAGE)))
else
BASE_IMAGE_DIGEST ?= $(shell { docker image inspect $(BASE_IMAGE) --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{else}}unknown{{end}}' 2>/dev/null || echo unknown; } | sed 's/^.*@//')
endif
PATCHMAN_REPO_URL ?= https://github.com/furlongm/patchman.git
PATCHMAN_COMMIT ?= $(shell git -C patchman-src rev-parse --verify HEAD 2>/dev/null || echo unknown)
COMPOSE_REPO_URL ?= local
API_KEY_NAME ?=
API_KEY_TTL ?= 365d
REPORT_SERVER ?= http://patchman-proxy
REPORT_HOSTNAME ?= make-test
REPORT_TAGS ?= make
BUILD_DATE ?= $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
VCS_REF ?= $(shell git rev-parse --verify HEAD 2>/dev/null || echo unknown)

.PHONY: help init clone build up rebuild down validate check test backup restore upgrade logs shell ps df \
	create-admin create-token send-report show-version show-sbom show-labels check-version check-tag
export FILE SERVICE
export API_KEY API_KEY_NAME API_KEY_TTL REPORT_SERVER REPORT_HOSTNAME REPORT_TAGS
export PATCHMAN_UID PATCHMAN_GID

SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

help: ## List common commands.
	@awk -F ':.*## ' '/^[a-z][a-z-]*:.*## / { printf "  %-16s %s\n", $$1, $$2 }' Makefile

init: ## Create .env from the sample if it is missing.
	@umask 077; test -e .env || cp .env.sample .env
	@printf '%s\n' \
		'Update .env file, set SECRET_KEY, POSTGRES_APP_PASSWORD and POSTGRES_ADMIN_PASSWORD.' \
		'Generate a separate value for each with openssl rand -hex 32.' \
		'To enable proxy admin access, set PROXY_ADMIN_PASSWORD_HASH in .env.' \
		'Generate the hash with openssl passwd -6 and enclose it in single quotes.'

clone:
	@echo "Cloning Patchman $(PATCHMAN_VERSION)..."
	rm -rf patchman-src
	git -c advice.detachedHead=false clone \
			--branch $(PATCHMAN_VERSION) \
			--depth 1 \
			$(PATCHMAN_REPO_URL) \
			patchman-src
	@git -C patchman-src describe --tags --exact-match --match "$(PATCHMAN_VERSION)" HEAD >/dev/null

build: clone ## Fetch the configured tag and build the image.
	@echo "Building patchman:$(PATCHMAN_VERSION)..."
	docker build --file docker/Dockerfile \
			--build-arg BASE_IMAGE=$(BASE_IMAGE) \
			--build-arg BASE_IMAGE_DIGEST=$(BASE_IMAGE_DIGEST) \
			--build-arg PATCHMAN_VERSION=$(PATCHMAN_VERSION) \
			--build-arg PATCHMAN_REPO_URL=$(PATCHMAN_REPO_URL) \
			--build-arg "PATCHMAN_COMMIT=$(PATCHMAN_COMMIT)" \
			--build-arg COMPOSE_REPO_URL=$(COMPOSE_REPO_URL) \
			--build-arg BUILD_DATE=$(BUILD_DATE) \
			--build-arg "VCS_REF=$(VCS_REF)" \
			$(if $(PATCHMAN_UID),--build-arg PATCHMAN_UID) \
			$(if $(PATCHMAN_GID),--build-arg PATCHMAN_GID) \
			-t patchman:$(PATCHMAN_VERSION) \
			-t patchman:latest \
			.

up: ## Start the stack and build the image if it is missing.
	@docker image inspect patchman:$(PATCHMAN_VERSION) >/dev/null 2>&1 || $(MAKE) build
	docker compose up -d --remove-orphans

rebuild: build ## Rebuild the image and restart the stack.
	docker compose up -d --remove-orphans

down: ## Stop the stack and keep named volumes.
	docker compose down --remove-orphans

validate: ## Validate the local Compose configuration.
	@for file in config/angie.conf config/local_settings.py config/postgres-init.sql; do \
		test -f "$$file" || { echo "Missing $$file from the repository checkout." >&2; exit 1; }; \
	done
	docker compose config --quiet

check: validate ## Check the running web app through Angie.
	docker compose exec -T patchman-proxy wget -q -O /dev/null http://127.0.0.1/

test: ## Build and test a fresh stack, then remove its containers and volumes.
	@bash scripts/test-stack.sh

backup: ## Dump the application database to FILE or a timestamped .sql.gz.
	@set -e; \
	if [[ -z "$$FILE" ]]; then (umask 077; mkdir -p backups); fi; \
	file="$${FILE:-backups/patchman-$$(date -u +%Y%m%dT%H%M%SZ).sql.gz}"; \
	tmp=$$(mktemp -- "$$file.tmp.XXXXXX"); \
	trap 'rm -f -- "$$tmp"' EXIT; \
	docker compose exec -T postgres sh -ec 'exec pg_dump --no-password --username="$$POSTGRES_APP_USER" --dbname="$$POSTGRES_DB" --clean --if-exists --no-owner --no-acl' \
		| { if [[ "$$file" == *.gz ]]; then gzip -c; else cat; fi; } > "$$tmp"; \
	mv -nT -- "$$tmp" "$$file"; \
	if [[ -e "$$tmp" ]]; then printf 'Backup already exists: %s\n' "$$file" >&2; exit 1; fi; \
	printf 'Backup written to %s\n' "$$file"

restore: ## Import a .sql or .sql.gz backup into the running PostgreSQL service.
	@set -e; \
	test -n "$$FILE" && test -f "$$FILE" && test -s "$$FILE" || { echo "Usage: make restore FILE=<backup.sql[.gz]>" >&2; exit 1; }; \
	if [[ "$$FILE" == *.gz ]]; then gzip -t -- "$$FILE"; fi; \
	{ if [[ "$$FILE" == *.gz ]]; then gzip -dc -- "$$FILE"; else cat -- "$$FILE"; fi; } \
		| docker compose exec -T postgres sh -ec 'exec psql --no-password --username="$$POSTGRES_APP_USER" --dbname="$$POSTGRES_DB" --set=ON_ERROR_STOP=1 --single-transaction --file=-'

upgrade: check-tag ## Set PATCHMAN_VERSION for a version change, then run make upgrade.
	@echo "Upgrading to Patchman $(PATCHMAN_VERSION). Keep the current tag in .env to rebuild the same Patchman version."
	@echo "After backup, patchman-init adjusts data and static volume ownership before running migrations."
	@echo "Build starts in 15 seconds. Press Ctrl+C to cancel."
	@sleep 15
	$(MAKE) build
	docker compose stop patchman-web patchman-worker patchman-beat
	$(MAKE) backup || { docker compose start patchman-web patchman-worker patchman-beat; exit 1; }
	docker compose up -d --remove-orphans

logs: ## Follow logs for all services or for SERVICE.
	docker compose logs -f $${SERVICE:+"$$SERVICE"}

shell: ## Open a shell in patchman-web or in SERVICE.
	docker compose exec "$${SERVICE:-patchman-web}" sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; fi; exec sh'

ps: ## Show containers, services, status and ports.
	@docker compose ps --all --no-trunc \
		--format '{{.Name}}\t{{.Service}}\t{{.Status}}\t{{or .Ports "-"}}' | \
		awk -F '\t' '\
			BEGIN { \
				columns = split("NAME SERVICE STATUS PORTS", headers, " "); \
				for (i = 1; i <= columns; i++) { cells[0,i] = headers[i]; width[i] = length(headers[i]); } \
			} \
			{ \
				for (i = 1; i <= columns; i++) { \
					cells[NR,i] = $$i; \
					if (length($$i) > width[i]) width[i] = length($$i); \
				} \
			} \
			END { \
				for (row = 0; row <= NR; row++) { \
					port_count = split(cells[row,columns], ports, /,[[:space:]]*/); \
					for (line = 1; line <= port_count; line++) { \
						for (i = 1; i < columns; i++) printf "%-*s  ", width[i], (line == 1 ? cells[row,i] : ""); \
						print ports[line]; \
					} \
				} \
			}'

df: ## Show disk usage for this Compose project's volumes.
	@set -e; \
	project=$$(docker compose config | awk '/^name:/ { gsub(/[^a-z0-9_-]/, "", $$2); print $$2 }'); \
	test -n "$$project" || { echo "Could not determine the Compose project name." >&2; exit 1; }; \
	volumes=$$(docker volume ls --quiet --filter "label=com.docker.compose.project=$$project"); \
	if [[ -z "$$volumes" ]]; then echo "No volumes found for $$project."; exit 0; fi; \
	docker system df --verbose | awk -v names="$$volumes" '\
		BEGIN { \
			count = split(names, volumes, /[[:space:]]+/); \
			for (i = 1; i <= count; i++) selected[volumes[i]] = 1; \
			printf "%-36s %5s  %s\n", "VOLUME", "LINKS", "SIZE"; \
		} \
		/^Local Volumes space usage:/ { volume_section = 1; next } \
		/^Build cache usage:/ { volume_section = 0 } \
		volume_section && $$1 in selected { printf "%-36s %5s  %s %s\n", $$1, $$2, $$3, $$4 }'

create-admin: ## Create or update the administrator, prompting if needed.
	@code=$$(cat scripts/create_admin.py) && \
	docker compose run --rm --no-deps patchman-admin bash -ec '\
		if [[ -z "$$ADMIN_PASSWORD" ]]; then \
			if [[ ! -t 0 ]]; then \
				echo "Set ADMIN_PASSWORD or run make create-admin in a terminal." >&2; \
				exit 1; \
			fi; \
			IFS= read -rs -p "Administrator password: " ADMIN_PASSWORD; \
			printf "\n" >&2; \
			IFS= read -rs -p "Confirm password: " confirmation; \
			printf "\n" >&2; \
			if [[ "$$ADMIN_PASSWORD" != "$$confirmation" ]]; then \
				echo "Passwords do not match." >&2; \
				exit 1; \
			fi; \
		fi; \
		if [[ -z "$$ADMIN_PASSWORD" || "$$ADMIN_PASSWORD" == change-me ]]; then \
			echo "Choose a non-empty password other than change-me." >&2; \
			exit 1; \
		fi; \
		export ADMIN_PASSWORD; \
		exec patchman-manage "$$@"' \
			bash shell -c "$$code"

create-token: ## Create an API key (default TTL: 365d).
	@code=$$(cat scripts/create_api_key.py) && \
		docker compose exec -T -e API_KEY_NAME -e API_KEY_TTL patchman-web \
			patchman-manage shell -c "$$code"

send-report: ## Upload a test report using API_KEY or a temporary key.
	@set -e; \
	key="$$API_KEY"; \
	if [[ -z "$$key" ]]; then key=$$($(MAKE) -s create-token API_KEY_TTL=15m); fi; \
	REPORT_API_KEY="$$key" docker compose exec -T \
			-e REPORT_SERVER -e REPORT_API_KEY -e REPORT_HOSTNAME -e REPORT_TAGS \
			patchman-web bash -c 'conf=$$(mktemp); printf "server=%s\\nprotocol=2\\napi_key=%s\\ntags=%s\\nreport=false\\ncurl_options=\"--connect-timeout 10 --max-time 60\"\\n" "$$REPORT_SERVER" "$$REPORT_API_KEY" "$$REPORT_TAGS" > "$$conf"; /srv/patchman/client/patchman-client -c "$$conf" -n -H "$$REPORT_HOSTNAME" -t "$$REPORT_TAGS" -p 2 -k "$$REPORT_API_KEY" -r; rc=$$?; rm -f "$$conf"; exit $$rc'

show-version: ## Print the configured version and source URLs.
	@echo "PATCHMAN_VERSION=$(PATCHMAN_VERSION)"
	@echo "BASE_IMAGE=$(BASE_IMAGE)"
	@echo "BASE_IMAGE_DIGEST=$(BASE_IMAGE_DIGEST)"
	@echo "PATCHMAN_REPO_URL=$(PATCHMAN_REPO_URL)"
	@echo "PATCHMAN_COMMIT=$(PATCHMAN_COMMIT)"
	@echo "COMPOSE_REPO_URL=$(COMPOSE_REPO_URL)"

show-sbom: ## Print the CycloneDX SBOM from the local Patchman image.
	@docker run --rm --pull=never --network=none --entrypoint /bin/cat "patchman:$(PATCHMAN_VERSION)" /sbom.json

show-labels:
	@if docker image inspect patchman:$(PATCHMAN_VERSION) >/dev/null 2>&1; then \
			docker image inspect patchman:$(PATCHMAN_VERSION) \
					--format '{{range $$k, $$v := .Config.Labels}}{{$$k}}={{$$v}}{{"\n"}}{{end}}' \
			| sort; \
	else \
			echo "Image patchman:$(PATCHMAN_VERSION) is not built"; \
			exit 1; \
	fi

check-version:
	@echo "Makefile patchman version: $(PATCHMAN_VERSION)"
	@if docker image inspect patchman:$(PATCHMAN_VERSION) >/dev/null 2>&1; then \
			echo -n "Image patchman version: "; \
			docker inspect patchman:$(PATCHMAN_VERSION) \
					--format '{{ index .Config.Labels "org.opencontainers.image.version" }}'; \
			echo -n "Image revision: "; \
			docker inspect patchman:$(PATCHMAN_VERSION) \
					--format '{{ index .Config.Labels "org.opencontainers.image.revision" }}'; \
			echo -n "Upstream Patchman commit: "; \
			docker inspect patchman:$(PATCHMAN_VERSION) \
					--format '{{ index .Config.Labels "io.patchman.upstream.revision" }}'; \
			echo -n "Image created: "; \
			docker inspect patchman:$(PATCHMAN_VERSION) \
					--format '{{ index .Config.Labels "org.opencontainers.image.created" }}'; \
	else \
			echo "Image patchman version: not built"; \
	fi

check-tag:
	@echo "Checking tag $(PATCHMAN_VERSION)..."
	@git ls-remote --exit-code --tags --refs "$(PATCHMAN_REPO_URL)" "refs/tags/$(PATCHMAN_VERSION)" >/dev/null
