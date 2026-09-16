# syntax=docker.io/docker/dockerfile:1.20
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS helper-builder

ARG TARGETARCH
COPY bicep/helpers /opt/bicep/helpers
RUN TARGETARCH="$TARGETARCH" bash /opt/bicep/helpers/build

FROM ghcr.io/dependabot/dependabot-updater-core

USER dependabot

ENV DEPENDABOT_NATIVE_HELPERS_PATH="/opt"
COPY --from=helper-builder --chown=dependabot:dependabot /opt/bicep/helpers/install-dir /opt/bicep/bin
COPY --chown=dependabot:dependabot --parents bicep common $DEPENDABOT_HOME/
COPY --chown=dependabot:dependabot updater $DEPENDABOT_HOME/dependabot-updater
