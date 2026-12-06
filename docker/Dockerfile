ARG BASE_IMAGE=docker.io/library/python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016

FROM ${BASE_IMAGE} AS builder


RUN apt-get update && apt-get install -y \
    gcc \
    pkg-config \
    libmagic-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /srv/patchman

COPY patchman-src/ .

RUN chmod -R a+rX /srv/patchman && \
    chmod 0755 client/patchman-client && \
    python -m venv /venv && \
    . /venv/bin/activate && \
    pip install --upgrade pip==26.3 setuptools==84.2.1 wheel==0.48.0 && \
    pip install . \
        gunicorn==27.0.1 \
        whitenoise==6.12.0 \
        'psycopg[binary]==3.3.9' && \
    python -m pip uninstall --yes pip


FROM ${BASE_IMAGE} AS runtime

ARG BASE_IMAGE
ARG BASE_IMAGE_DIGEST=unknown
ARG PATCHMAN_VERSION
ARG PATCHMAN_REPO_URL=unknown
ARG PATCHMAN_COMMIT=unknown
ARG COMPOSE_REPO_URL=local
ARG BUILD_DATE=unknown
ARG VCS_REF=unknown

ENV PATCHMAN_VERSION="${PATCHMAN_VERSION}" \
    PATCHMAN_REPO_URL="${PATCHMAN_REPO_URL}" \
    PATCHMAN_COMMIT="${PATCHMAN_COMMIT}" \
    COMPOSE_REPO_URL="${COMPOSE_REPO_URL}"

LABEL org.opencontainers.image.title="Patchman" \
      org.opencontainers.image.description="Unofficial Docker image for Patchman, a patch status monitoring system" \
      org.opencontainers.image.version="${PATCHMAN_VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.authors="patchman-docker contributors" \
      org.opencontainers.image.vendor="patchman-docker" \
      org.opencontainers.image.url="${PATCHMAN_REPO_URL}" \
      org.opencontainers.image.source="${COMPOSE_REPO_URL}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}" \
      org.opencontainers.image.base.digest="${BASE_IMAGE_DIGEST}" \
      io.patchman.base.python.version="${PYTHON_VERSION}" \
      io.patchman.base.python.sha256="${PYTHON_SHA256}" \
      io.patchman.upstream.version="${PATCHMAN_VERSION}" \
      io.patchman.upstream.repo="${PATCHMAN_REPO_URL}" \
      io.patchman.upstream.revision="${PATCHMAN_COMMIT}"


RUN apt-get update && apt-get upgrade -y && apt-get install -y \
    libmagic1 \
    curl \
    git \
    gosu \
    jq \
    && rm -rf /var/lib/apt/lists/* \
    && python -m pip uninstall --yes pip


    
COPY --from=builder /venv /venv
COPY --from=builder /srv/patchman /srv/patchman

ENV PATH="/venv/bin:${PATH}" \
    PYTHONPATH="/srv/patchman"

WORKDIR /srv/patchman

COPY docker/entrypoint.sh /entrypoint.sh

ARG PATCHMAN_UID=10000
ARG PATCHMAN_GID=10000

RUN chmod +x /entrypoint.sh && \
    groupadd --gid "$PATCHMAN_GID" patchman && \
    useradd --uid "$PATCHMAN_UID" --gid patchman --create-home --shell /bin/bash patchman && \
    install -d -o root -g root /srv/patchman/run && \
    install -d -o patchman -g patchman /run/patchman /var/lib/patchman /srv/patchman/run/static

# Installed Patchman resolves its Gunicorn static root relative to site-packages.
RUN site_packages="$(/venv/bin/python -c 'import sysconfig; print(sysconfig.get_path("purelib"))')" && \
    install -d "$site_packages/run" && \
    ln -sT /srv/patchman/run/static "$site_packages/run/static"

ENV HOME="/home/patchman"
USER patchman:patchman
EXPOSE 8000

ENTRYPOINT ["/entrypoint.sh"]

FROM ghcr.io/anchore/syft:v1.57.2@sha256:e97e20b6e6d1699c60296b66ab337941724f9bd06ac279d893eda89601fc4b2a AS sbom
USER 0:0
COPY --from=runtime / /image-root/
RUN ["/syft", "scan", "dir:/image-root", "-o", "cyclonedx-json=/sbom.json"]

FROM runtime
COPY --from=sbom /sbom.json /sbom.json
