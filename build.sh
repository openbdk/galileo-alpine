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
    rolefile="$(cd "$(dirname "$0")" && pwd)/overlay/etc/openbdk/nodes/${NODE}.node"
    [ -f "$rolefile" ] || { echo "no such node role: ${NODE}" >&2; exit 2; }
fi
# the boot menu offers only what the role can do: RAM when it fits there, Tor when Tor carries it
NODE_USB=no NODE_TOR=no
if [ -n "$NODE" ]; then
    NODE_USB=$(sh -c '. "$1"; echo "${NEEDS_USB:-no}"' _ "$rolefile")
    NODE_TOR=$(sh -c '. "$1"; echo "${TOR_OK:-no}"' _ "$rolefile")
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
    -e VERSION="$VERSION" -e ALPINE_BRANCH="$ALPINE_BRANCH" -e APORTS_REF="$APORTS_REF" -e APORTS_URL="$APORTS_URL" -e GALILEO_NODE="$NODE" -e GALILEO_NODE_USB="$NODE_USB" -e GALILEO_NODE_TOR="$NODE_TOR" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    docker.io/library/alpine:3.24 sh /src/scripts/build-in-alpine.sh
