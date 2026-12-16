#!/usr/bin/env bash
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
image="${1:?Pass the candidate image tag}"
[[ "${image##*/}" == *:* ]]
repository="${image%:*}"

# Read the actual base tag from FROM, keeping Renovate’s existing Dockerfile
# dependency and core pins as the single sources of truth.
base_image="$(sed -n 's/^FROM \(ghcr\.io\/remnawave\/node:[^ ]*\) AS node-base$/\1/p' "$dir/Dockerfile")"
node_version="${base_image#ghcr.io/remnawave/node:}"
node_version="${node_version%%@*}"
[[ "$node_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
revision="$(git -C "$dir" rev-parse HEAD)"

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

build_version="$node_version-xray${version#v}"
node_label=io.github.nargothrondir.remnanode.node.version
core_label=io.github.nargothrondir.remnanode.xray.version
checksum_label=io.github.nargothrondir.remnanode.xray.sha256

docker build --pull --platform linux/amd64 --tag "$image" \
  --label "org.opencontainers.image.version=$build_version" \
  --label "org.opencontainers.image.revision=$revision" \
  --label "org.opencontainers.image.base.name=$base_image" \
  --label "$node_label=$node_version" \
  --label "$core_label=$version" \
  --label "$checksum_label=$checksum" \
  "$dir"

# Verify image metadata against the same pins used for the binary checks.
check_label() {
  local actual
  actual="$(docker image inspect --format "{{ index .Config.Labels \"$1\" }}" "$image")"
  test "$actual" = "$2" || {
    echo "Image label $1 does not match the build metadata" >&2
    exit 1
  }
}
check_label org.opencontainers.image.version "$build_version"
check_label org.opencontainers.image.revision "$revision"
check_label org.opencontainers.image.base.name "$base_image"
check_label "$node_label" "$node_version"
check_label "$core_label" "$version"
check_label "$checksum_label" "$checksum"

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

# Create both readable aliases only after every check passes. The PR job
# exercises this too, without pushing anything to the registry.
docker tag "$image" "$repository:$node_version"
docker tag "$image" "$repository:$build_version"
