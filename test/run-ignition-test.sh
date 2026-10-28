#!/usr/bin/env bash
# run-ignition-test.sh ISO DEPLOY_DIR — put DEPLOY_DIR on a FAT disk image as bankonOS/deploy (as on a
# USB stick), then run test/ignition-test.py in a throwaway Debian container with /dev/kvm.
set -euo pipefail
iso="$(readlink -f "${1:?usage: run-ignition-test.sh ISO DEPLOY_DIR}")"
deploy="$(readlink -f "${2:?usage: run-ignition-test.sh ISO DEPLOY_DIR}")"
here="$(cd "$(dirname "$0")" && pwd)"
rt="$(command -v podman || command -v docker)"   # podman preferred
"$rt" run --rm -m 2500m --device /dev/kvm -v "$iso:/iso.iso:ro" -v "$deploy:/deploy:ro" -v "$here:/t:ro" \
    docker.io/library/debian:trixie bash -c '
  set -e
  apt-get update -qq >/dev/null && apt-get install -y -qq --no-install-recommends qemu-system-x86 python3 dosfstools mtools >/dev/null 2>&1
  mb=$(( $(du -sm /deploy | cut -f1) * 12 / 10 + 32 ))
  truncate -s ${mb}M /key.img && mkfs.vfat -F 32 -n KEY /key.img >/dev/null
  mmd -i /key.img ::/bankonOS && mcopy -s -i /key.img /deploy ::/bankonOS/deploy
  python3 /t/ignition-test.py /iso.iso /key.img'
