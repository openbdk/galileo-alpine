#!/bin/sh
# Runs inside alpine:3.24 (see ../build.sh). Builds the ISO with aports'
# mkimage.sh and the galileo profile, then writes release/<version>/.
set -eu
: "${VERSION:?}" "${ALPINE_BRANCH:?}" "${APORTS_REF:?}"
cd /src

# Under rootless podman apk cannot keep abuild-sudo's setuid bit and reports an
# error; abuild-sudo is not used here (mkimage runs as the build user), so accept
# that and check the tools that are actually needed.
apk add -q alpine-sdk alpine-conf syslinux xorriso squashfs-tools grub grub-efi mtools dosfstools git openrc \
    || echo "apk reported errors (rootless: abuild-sudo setuid) — checking the tools instead"
for t in abuild-keygen fakeroot mksquashfs xorriso grub-mkimage mformat git; do
    # (openrc provides /etc/rc.conf, which the overlay carries with rc_parallel on)
    command -v "$t" >/dev/null || { echo "missing build tool: $t"; exit 1; }
done
[ -f /etc/rc.conf ] || { echo "missing /etc/rc.conf (openrc)"; exit 1; }
# the mounted trees belong to the host user; let git read them for the manifest
git config --global --add safe.directory "*"

# aports scripts, pinned to a commit of the release branch
APORTS_URL="${APORTS_URL:-https://gitlab.alpinelinux.org/alpine/aports.git}"
if [ ! -d /work/aports/.git ]; then
    rm -rf /work/aports
    git clone -q --filter=blob:none --no-checkout "$APORTS_URL" /work/aports
fi
git -C /work/aports remote set-url origin "$APORTS_URL"
git -C /work/aports fetch -q --depth 1 origin "$APORTS_REF"
# a mirror serves the commit asked for, or nothing is built
[ "$(git -C /work/aports rev-parse FETCH_HEAD)" = "$APORTS_REF" ] || { echo "aports: ${APORTS_URL} did not serve ${APORTS_REF}" >&2; exit 1; }
git -C /work/aports -c advice.detachedHead=false checkout -q FETCH_HEAD -- scripts
cp profile/mkimg.galileo.sh profile/genapkovl-galileo.sh /work/aports/scripts/

# mkimage signs the ISO's apk index with a build key; its public half rides on the ISO (and in the initramfs) so apk
# trusts the ISO repository and nothing else new. The key is made once and kept in the work volume: mkimage caches the
# kernel/initramfs section and the apks section separately, so a new key per build leaves a cached initramfs trusting
# an old key while a rebuilt APKINDEX is signed with the new one ("UNTRUSTED signature", no /sbin/init at boot).
adduser -D build 2>/dev/null || true
addgroup build abuild 2>/dev/null || true
mkdir -p /work/abuild /home/build/.abuild
chown -R build /home/build/.abuild   # abuild-keygen runs as build and writes here
if ! ls /work/abuild/*.rsa >/dev/null 2>&1; then
    su build -c 'abuild-keygen -n -a' >/dev/null 2>&1
    cp /home/build/.abuild/*.rsa /home/build/.abuild/*.rsa.pub /work/abuild/
    # a new key: what an earlier key signed and cached must not be reused
    rm -rf /work/cache
fi
key=$(ls /work/abuild/*.rsa | head -1)
cp /work/abuild/*.rsa /work/abuild/*.rsa.pub /home/build/.abuild/
echo "PACKAGER_PRIVKEY=\"/home/build/.abuild/$(basename "$key")\"" > /home/build/.abuild/abuild.conf
chown -R build /home/build/.abuild
cp /work/abuild/*.rsa.pub /etc/apk/keys/

mkdir -p /work/iso /work/cache
# mkimage caches the apkovl section keyed on the generator script alone, so an
# overlay change would silently reuse the old overlay: always rebuild it.
rm -rf /work/cache/apkovl_* /work/iso/*
chown -R build /work
# the image carries its own source: the commit it is built from (git archive of HEAD, so only what is committed),
# at /opt/openbdk/src, which openbdk-image builds bankon.iso, openBDK node images and Galileo Alpine from
rm -rf /work/overlay && cp -a /src/overlay /work/overlay
mkdir -p /work/overlay/opt/openbdk/src
git -C /src archive --format=tar.gz --prefix=galileo-alpine/ HEAD > /work/overlay/opt/openbdk/src/galileo-alpine.tar.gz
{
    echo "galileo-alpine $(git -C /src rev-parse HEAD)"
    echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ) as ${GALILEO_NODE:+openbdk-${GALILEO_NODE}-}${VERSION}"
    [ -z "$(git -C /src status --porcelain -- . ':!release' ':!dist' 2>/dev/null)" ] || echo "note: the build tree had uncommitted changes; the source here is the commit, not them"
    echo "sha256 $(sha256sum /work/overlay/opt/openbdk/src/galileo-alpine.tar.gz | cut -d' ' -f1)  galileo-alpine.tar.gz"
} > /work/overlay/opt/openbdk/src/SOURCE.txt
export GALILEO_OVERLAY=/work/overlay
GALILEO_NODE="${GALILEO_NODE:-}" GALILEO_NODE_USB="${GALILEO_NODE_USB:-no}" GALILEO_NODE_TOR="${GALILEO_NODE_TOR:-no}"
su build -c "cd /work/aports/scripts && GALILEO_OVERLAY=$GALILEO_OVERLAY GALILEO_NODE=$GALILEO_NODE GALILEO_NODE_USB=$GALILEO_NODE_USB GALILEO_NODE_TOR=$GALILEO_NODE_TOR sh mkimage.sh \
    --tag $ALPINE_BRANCH --outdir /work/iso --workdir /work/cache --arch x86_64 --profile galileo \
    --repository https://dl-cdn.alpinelinux.org/alpine/$ALPINE_BRANCH/main \
    --repository https://dl-cdn.alpinelinux.org/alpine/$ALPINE_BRANCH/community"

iso=$(ls /work/iso/alpine-galileo-*-x86_64.iso | head -1)
[ -f "$iso" ] || { echo "no ISO produced"; exit 1; }
if [ -n "$GALILEO_NODE" ]; then out="/src/release/$VERSION-$GALILEO_NODE"; name="openbdk-$GALILEO_NODE-$VERSION-x86_64.iso"
else out="/src/release/$VERSION"; name="galileo-alpine-$VERSION-x86_64.iso"; fi
mkdir -p "$out"
cp "$iso" "/out/$name"
( cd /out && sha256sum "$name" > "$name.sha256" && sha512sum "$name" > "$name.sha512" )
cp "/out/$name.sha256" "/out/$name.sha512" "$out/"

# manifest: what is on the ISO, exactly
xorriso -osirrox on -indev "/out/$name" -extract /apks /tmp/apks >/dev/null 2>&1
{
    echo "{"
    echo "  \"version\": \"$VERSION\","
    echo "  \"node\": \"${GALILEO_NODE:-}\","
    echo "  \"alpine\": \"$ALPINE_BRANCH\","
    echo "  \"aports_commit\": \"$(git -C /work/aports rev-parse FETCH_HEAD)\","
    echo "  \"built\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
    echo "  \"iso\": \"$name\","
    echo "  \"sha256\": \"$(cut -d' ' -f1 "/out/$name.sha256")\","
    echo "  \"size_bytes\": $(stat -c %s "/out/$name"),"
    echo "  \"galileo_commit\": \"$(git -C /src rev-parse HEAD 2>/dev/null || echo unknown)\","
    echo "  \"packages\": ["
    find /tmp/apks -name '*.apk' | sed 's#.*/##; s#\.apk$##' | sort | sed 's/.*/    "&"/' | paste -sd, - | sed 's/,/,\n/g'
    echo "  ]"
    echo "}"
} > "$out/MANIFEST.json"
cp /src/vendor.lock "$out/vendor.lock"
chown -R "$HOST_UID:$HOST_GID" "$out" /out 2>/dev/null || true
echo "built $name ($(du -h "/out/$name" | cut -f1))"
