# Preserve the Node runtime and replace only the verified Xray binary.
FROM ghcr.io/remnawave/node:2.8.0 AS node-base

FROM node-base AS verified-core
ARG TARGETARCH
ARG XRAY_VERSION=v26.11.10-1249
ARG XRAY_SHA256=ece0cc805e063729a9a0fd3ee5e65b4a00c8e803daf5d1aed3fba7ea44d31ed3
RUN set -eu; \
    test "${TARGETARCH}" = amd64; \
    wget -q -O /tmp/xray "https://github.com/Jolymmiles/Xray-core/releases/download/${XRAY_VERSION}/Xray-linux-64"; \
    printf '%s  %s\n' "${XRAY_SHA256}" /tmp/xray | sha256sum -c -

FROM node-base
COPY --from=verified-core --chmod=0755 /tmp/xray /usr/local/bin/xray
