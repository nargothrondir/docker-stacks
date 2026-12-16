#!/usr/bin/env bash
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
image="${1:?Pass the candidate image tag}"

# Renovate updates both pins together. Refuse a stale or mismatched digest
# instead of letting a version-only change silently enter the build.
version="$(sed -n 's/^ARG CORE_VERSION=//p' "$dir/Dockerfile")"
checksum="$(sed -n 's/^ARG CORE_SHA256=//p' "$dir/Dockerfile")"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-[0-9]+$ ]]
[[ "$checksum" =~ ^[a-f0-9]{64}$ ]]
expected="$(curl --fail --silent --show-error --location --retry 3 \
  "https://api.github.com/repos/Jolymmiles/Xray-core/releases/tags/$version" | \
  jq -er '[.assets[] | select(.name == "Xray-linux-64") | .digest] | if length == 1 then .[0] else error("Expected one binary asset") end')"
test "$expected" = "sha256:$checksum" || {
  echo "Pinned SHA256 does not match the GitHub release asset" >&2
  exit 1
}

docker build --pull --platform linux/amd64 --tag "$image" "$dir"

source="$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.source" }}' "$image")"
test "$source" = "https://github.com/nargothrondir/docker-stacks" || {
  echo "Image must link to the publishing repository" >&2
  exit 1
}

# No live credentials, host network, or writable filesystem during tests.
sandbox=(--rm --network none --read-only --cap-drop ALL
         --security-opt no-new-privileges --user 65534:65534)
actual="$(docker run "${sandbox[@]}" --entrypoint sha256sum "$image" /usr/local/bin/rw-core | awk '{print $1}')"
test "$actual" = "$checksum"
docker run "${sandbox[@]}" --entrypoint /usr/local/bin/rw-core "$image" version
docker run "${sandbox[@]}" \
  --mount "type=bind,source=$dir/smoke-test.js,target=/tmp/smoke-test.js,readonly" \
  --entrypoint node "$image" /tmp/smoke-test.js
