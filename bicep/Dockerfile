# syntax=docker.io/docker/dockerfile:1.20
FROM scratch AS bicep-local

FROM ghcr.io/dependabot/dependabot-updater-core
ARG TARGETARCH

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
       libicu-dev \
  && rm -rf /var/lib/apt/lists/*

# See https://github.com/Azure/bicep/releases
# TODO: Bump BICEP_VERSION and checksums to the first Bicep release shipping
# `bicep dependency` (schemaVersion 1, REP 0028) once published.
ARG BICEP_VERSION=v0.49.2
ARG BICEP_AMD64_CHECKSUM=0ab9de90c2493f206f8281bae74f9ee2d5ed3605548dab1adf41fef185e1f7c5
ARG BICEP_ARM64_CHECKSUM=48d8f152bd78c8848a41a07ac2d12b573306d9329fc961a85354a98a95cc275e

RUN --mount=type=bind,from=bicep-local,target=/tmp/bicep-local set -eu \
  && case "${TARGETARCH}" in \
       amd64) BICEP_ARCH="x64"; BICEP_CHECKSUM="${BICEP_AMD64_CHECKSUM}" ;; \
       arm64) BICEP_ARCH="arm64"; BICEP_CHECKSUM="${BICEP_ARM64_CHECKSUM}" ;; \
       *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
     esac \
  && mkdir -p /opt/bicep \
  && if [ -f "/tmp/bicep-local/bicep-linux-${BICEP_ARCH}" ]; then \
       cp "/tmp/bicep-local/bicep-linux-${BICEP_ARCH}" /opt/bicep/bicep; \
     elif [ -f "/tmp/bicep-local/bicep" ]; then \
       cp "/tmp/bicep-local/bicep" /opt/bicep/bicep; \
     else \
       curl -fsSL "https://downloads.bicep.azure.com/${BICEP_VERSION}/bicep-linux-${BICEP_ARCH}" -o /opt/bicep/bicep \
       && printf "%s  /opt/bicep/bicep\n" "${BICEP_CHECKSUM}" | sha256sum -c -; \
     fi \
  && chmod +x /opt/bicep/bicep

ENV PATH="/opt/bicep:${PATH}"

USER dependabot

COPY --chown=dependabot:dependabot --parents bicep common $DEPENDABOT_HOME/
COPY --chown=dependabot:dependabot updater $DEPENDABOT_HOME/dependabot-updater
