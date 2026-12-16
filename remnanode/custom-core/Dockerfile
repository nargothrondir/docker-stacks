# Preserve the Node runtime and replace only the verified Xray binary.
FROM ghcr.io/remnawave/node:2.8.0 AS node-base

FROM node-base AS verified-core
ARG TARGETARCH
ARG CORE_VERSION=v26.11.10-1249
ARG CORE_SHA256=ece0cc805e063729a9a0fd3ee5e65b4a00c8e803daf5d1aed3fba7ea44d31ed3
RUN set -eu; \
    test "${TARGETARCH}" = amd64; \
    wget -q -O /tmp/xray "https://github.com/Jolymmiles/Xray-core/releases/download/${CORE_VERSION}/Xray-linux-64"; \
    printf '%s  %s\n' "${CORE_SHA256}" /tmp/xray | sha256sum -c -

FROM node-base
# The base image points at the upstream Node repository; GHCR must link
# this derived package to the repository that publishes it instead.
LABEL org.opencontainers.image.source="https://github.com/nargothrondir/docker-stacks"
COPY --from=verified-core --chmod=0755 /tmp/xray /usr/local/bin/xray
