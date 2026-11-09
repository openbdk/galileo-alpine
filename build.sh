#!/usr/bin/env bash
# build.sh VERSION [--node ROLE] — build galileo-alpine-VERSION-x86_64.iso in an alpine
# container (podman or docker). Output: dist/ (ISO + checksums) and
# release/VERSION/ (checksums, MANIFEST.json, vendor.lock) for git.
# --node ROLE (a file in overlay/etc/openbdk/nodes/): a standalone openBDK node image,
# openbdk-ROLE-VERSION-x86_64.iso, whose boot menu brings that validator, relayer or full
# node up in RAM, on a USB data partition, or over Tor only (release/VERSION-ROLE/).
set -euo pipefail
VERSION="${1:?usage: build.sh VERSION [--node ROLE] (e.g. 0.1.0)}"
NODE=""
if [ "${2:-}" = "--node" ]; then
    NODE="${3:?--node ROLE}"
    [ -f "$(cd "$(dirname "$0")" && pwd)/overlay/etc/openbdk/nodes/${NODE}.node" ] || { echo "no such node role: ${NODE}" >&2; exit 2; }
fi
ALPINE_BRANCH="${ALPINE_BRANCH:-v3.24}"
APORTS_REF="${APORTS_REF:-de51ebac9230046e58032d397ee1f0a10a069627}"   # 3.24-stable, 2026-09-25
# any mirror of aports will do (e.g. https://github.com/alpinelinux/aports.git): the commit decides
APORTS_URL="${APORTS_URL:-https://gitlab.alpinelinux.org/alpine/aports.git}"
here="$(cd "$(dirname "$0")" && pwd)"
# podman preferred, docker as the fallback
rt="$(command -v podman || command -v docker)" || { echo "podman or docker required" >&2; exit 1; }
mkdir -p "${here}/dist"
"$rt" run --rm \
    -v "${here}:/src" -v "${here}/dist:/out" -v galileo-alpine-work:/work \
    -e VERSION="$VERSION" -e ALPINE_BRANCH="$ALPINE_BRANCH" -e APORTS_REF="$APORTS_REF" -e APORTS_URL="$APORTS_URL" -e GALILEO_NODE="$NODE" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    docker.io/library/alpine:3.24 sh /src/scripts/build-in-alpine.sh
