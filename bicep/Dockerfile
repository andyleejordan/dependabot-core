# syntax=docker.io/docker/dockerfile:1.20
FROM ghcr.io/dependabot/dependabot-updater-core
ARG TARGETARCH

# See https://github.com/Azure/bicep/releases
# TODO: Bump BICEP_VERSION and checksums to >= v0.50.0 once a release shipping
# `bicep dependency outdated|update` (schemaVersion 1) is published.
# TODO: Bump to the first Bicep release shipping `bicep dependency` (schemaVersion 1, REP 0028)
# and update the SHA256 checksums below once that release is published.
ARG BICEP_VERSION=v0.49.2
ARG BICEP_AMD64_CHECKSUM=0ab9de90c2493f206f8281bae74f9ee2d5ed3605548dab1adf41fef185e1f7c5
ARG BICEP_ARM64_CHECKSUM=48d8f152bd78c8848a41a07ac2d12b573306d9329fc961a85354a98a95cc275e

RUN set -eu \
  && case "${TARGETARCH}" in \
       amd64) BICEP_ARCH="x64"; BICEP_CHECKSUM="${BICEP_AMD64_CHECKSUM}" ;; \
       arm64) BICEP_ARCH="arm64"; BICEP_CHECKSUM="${BICEP_ARM64_CHECKSUM}" ;; \
       *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
     esac \
  && mkdir -p /opt/bicep \
  && curl -fsSL "https://downloads.bicep.azure.com/releases/${BICEP_VERSION}/bicep-linux-${BICEP_ARCH}" -o /opt/bicep/bicep \
  && printf "%s  /opt/bicep/bicep\n" "${BICEP_CHECKSUM}" | sha256sum -c - \
  && chmod +x /opt/bicep/bicep

ENV PATH="/opt/bicep:${PATH}"

USER dependabot

COPY --chown=dependabot:dependabot --parents bicep common $DEPENDABOT_HOME/
COPY --chown=dependabot:dependabot updater $DEPENDABOT_HOME/dependabot-updater
