#!/usr/bin/env bash
set -euo pipefail

test_project=patchman-docker-test
project_label="label=com.docker.compose.project=$test_project"
cleanup_needed=0
backup_dir=
test_phase="checking for existing containers and test resources"

finish_test() {
    local result=$?
    trap - EXIT
    if [[ -n "$backup_dir" ]] && ! rm -rf -- "$backup_dir"; then
        echo "Could not remove the test backup directory: $backup_dir" >&2
        if (( result == 0 )); then
            test_phase="removing the test backup"
            result=1
        fi
    fi
    if (( cleanup_needed )); then
        if (( result != 0 )); then
            docker compose logs --tail 40 >&2 || true
        fi
        if ! docker compose down --volumes --remove-orphans; then
            echo "Test cleanup failed. Remove the $test_project resources before retrying." >&2
            if (( result == 0 )); then
                test_phase="removing test resources"
                result=1
            fi
        fi
    fi

    if (( result == 0 )); then
        echo "Patchman test: SUCCESS"
    else
        printf 'Patchman test: FAILURE while %s (exit %d)\n' "$test_phase" "$result" >&2
    fi
    exit "$result"
}

trap finish_test EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

previous_umask=$(umask)
umask 077
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/$test_project-$UID.lock"
umask "$previous_umask"
if ! flock -n 9; then
    echo "Another Patchman test is already running." >&2
    exit 1
fi

run_make() {
    MAKEFLAGS= make --no-print-directory "$@"
}

test_containers=$(docker ps --all --quiet --filter "$project_label")
test_volumes=$(docker volume ls --quiet --filter "$project_label")
test_networks=$(docker network ls --quiet --filter "$project_label")
if [[ -n "$test_containers$test_volumes$test_networks" ]]; then
    echo "The $test_project project already has Docker resources." >&2
    echo "To remove that test project, run: SECRET_KEY=cleanup docker compose --env-file .env.sample -f compose.yml -p $test_project down --volumes --remove-orphans" >&2
    exit 1
fi

export PATCHMAN_HTTP_PORT=0 PATCHMAN_ADMIN_PORT=0 PATCHMAN_FLOWER_PORT=0
export PATCHMAN_WEB_REPLICAS=1 PATCHMAN_WORKER_REPLICAS=1
export POSTGRES_HOST=postgres POSTGRES_PORT=5432 POSTGRES_DB=patchman POSTGRES_APP_USER=patchman
export POSTGRES_APP_PASSWORD POSTGRES_ADMIN_PASSWORD SECRET_KEY ADMIN_PASSWORD
POSTGRES_APP_PASSWORD=$(openssl rand -hex 32)
POSTGRES_ADMIN_PASSWORD=$(openssl rand -hex 32)
SECRET_KEY=$(openssl rand -hex 32)
ADMIN_PASSWORD=$(openssl rand -hex 32)
export ADMIN_USER=patchman-test ADMIN_EMAIL=patchman-test@example.invalid
export CELERY_BROKER_URL=redis://valkey:6379/1 PATCHMAN_CACHE_URL=redis://valkey:6379/0
export PROXY_ADMIN_HTPASSWD='admin:!'
export REPORT_SERVER=http://patchman-proxy REPORT_HOSTNAME=patchman-e2e REPORT_TAGS=e2e

current_options=()
if [[ ! -f .env && -z "${COMPOSE_ENV_FILES:-}" ]]; then
    current_options=(--env-file .env.sample)
fi
current_containers=$(docker compose "${current_options[@]}" ps --all --quiet)
if [[ -n "$current_containers" ]]; then
    echo "The current Compose project has containers. Run make down before make test." >&2
    exit 1
fi

export COMPOSE_FILE=compose.yml COMPOSE_PROJECT_NAME="$test_project" COMPOSE_PROFILES=
export COMPOSE_ENV_FILES=.env.sample PATCHMAN_ENV_FILE=.env.sample

test_phase="building the image"
run_make build
cleanup_needed=1
test_phase="starting the Compose stack"
docker compose up --detach --wait --wait-timeout 180
test_phase="checking the web app through Angie"
run_make check
test_phase="creating the administrator"
run_make create-admin
test_phase="creating the API key"
token=$(run_make -s create-token API_KEY_TTL=15m API_KEY_NAME=e2e)
if [[ -z "$token" ]]; then
    echo "Could not obtain an API key for the test report." >&2
    exit 1
fi
test_phase="sending the report"
API_KEY="$token" run_make send-report

test_phase="checking the processed report in PostgreSQL"
docker compose exec -T -e REPORT_HOSTNAME patchman-web patchman-manage shell <<'PY'
import os
from time import monotonic, sleep

from django.db import connection

from hosts.models import Host
from reports.models import Report
from reports.tasks import process_report

if connection.vendor != "postgresql":
    raise SystemExit(f"Expected PostgreSQL, got {connection.vendor}.")

hostname = os.environ["REPORT_HOSTNAME"]
report = Report.objects.get(host=hostname)
if not report.processed:
    process_report.delay(report.pk)

deadline = monotonic() + 120
while monotonic() < deadline:
    report.refresh_from_db(fields=["processed"])
    if report.processed and Host.objects.filter(hostname=hostname).exists():
        print(f"Report {report.pk} for {hostname} was processed.")
        break
    sleep(2)
else:
    raise SystemExit(f"Report {report.pk} for {hostname} was not processed within 120 seconds.")
PY

test_phase="backing up the test database"
backup_dir=$(mktemp -d)
backup_file="$backup_dir/patchman.sql.gz"
run_make backup FILE="$backup_file"

test_phase="deleting the test report before restore"
docker compose exec -T -e REPORT_HOSTNAME patchman-web patchman-manage shell <<'PY'
import os

from reports.models import Report

report = Report.objects.get(host=os.environ["REPORT_HOSTNAME"])
report.delete()
PY

test_phase="restoring the test database"
run_make restore FILE="$backup_file"

test_phase="checking the restored report"
docker compose exec -T -e REPORT_HOSTNAME patchman-web patchman-manage shell <<'PY'
import os

from hosts.models import Host
from reports.models import Report

hostname = os.environ["REPORT_HOSTNAME"]
report = Report.objects.get(host=hostname)
if not report.processed or not Host.objects.filter(hostname=hostname).exists():
    raise SystemExit(f"Restore did not recover the processed report and host for {hostname}.")

print(f"Restore recovered processed report {report.pk} for {hostname}.")
PY
