#!/usr/bin/env bash
#####################################################################
# prepare_magisk.sh — download Magisk binaries and stage the device-side
# magisk-adb payload that the recovery chain expects at:
#   /data/local/tmp/magisk-adb/
#     setup.sh        (from scripts/magisk-device-noh.sh, renamed)
#     magisk          (arm64, from Magisk v31.1 release apk)
#     magiskpolicy    (arm64)
#     magiskboot      (arm64)
#     magiskinit      (arm64)
#     busybox         (arm64)
#
# Run this ONCE on a fresh phone after exploit root is available (or from a
# working adb shell). It only downloads from topjohnwu/Magisk GitHub release
# and pushes files — it does NOT modify system partitions.
#
# Usage:
#   bash prepare_magisk.sh          # download + push to connected device
#   bash prepare_magisk.sh --local  # download only, keep in ./magisk-payload/
#####################################################################
set -e
export MSYS_NO_PATHCONV=1

HERE="$(cd "$(dirname "$0")" && pwd)"
PAYLOAD="$HERE/../magisk-payload"
DEV="${NOH_DEVICE:-$(adb devices 2>/dev/null | awk '$2=="device" && $1 !~ /^emulator-/ {print $1; exit}')}"

MAGISK_VERSION="v31.1"
RELEASE_URL="https://github.com/topjohnwu/Magisk/releases/download/${MAGISK_VERSION}/Magisk-${MAGISK_VERSION}.apk"

mkdir -p "$PAYLOAD"
APK="$PAYLOAD/Magisk.apk"
if [ ! -s "$APK" ]; then
  echo "[*] downloading Magisk ${MAGISK_VERSION} ..."
  curl -fSL --retry 3 -o "$APK" "$RELEASE_URL"
else
  echo "[*] using cached $APK"
fi

# arm64 binaries live in lib/arm64-v8a/ of the apk, named libmagisk.so etc
echo "[*] extracting arm64 binaries ..."
TMP="$PAYLOAD/_unzip"
rm -rf "$TMP"; mkdir -p "$TMP"
if command -v unzip >/dev/null 2>&1; then
  unzip -q -o "$APK" 'lib/arm64-v8a/*' -d "$TMP"
else
  python - "$APK" "$TMP" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for n in z.namelist():
    if n.startswith('lib/arm64-v8a/'):
        z.extract(n, sys.argv[2])
PY
fi

declare -A BINMAP=(
  [libmagisk.so]=magisk
  [libmagiskpolicy.so]=magiskpolicy
  [libmagiskboot.so]=magiskboot
  [libmagiskinit.so]=magiskinit
  [libbusybox.so]=busybox
)
for lib in "${!BINMAP[@]}"; do
  src="$TMP/lib/arm64-v8a/$lib"
  dst="$PAYLOAD/${BINMAP[$lib]}"
  if [ ! -f "$src" ]; then
    echo "[!] missing $lib in apk (Magisk version mismatch?)" >&2
    continue
  fi
  cp "$src" "$dst"; chmod 755 "$dst"
  echo "    $dst"
done

cp "$HERE/magisk-device-noh.sh" "$PAYLOAD/setup.sh"
chmod 755 "$PAYLOAD/setup.sh"
cp "$HERE/../scripts/su" "$PAYLOAD/../su" 2>/dev/null || true

rm -rf "$TMP"
echo "[*] payload ready at $PAYLOAD"

if [ "${1:-}" = "--local" ]; then
  echo "[*] --local: skipping adb push"
  exit 0
fi

[ -z "$DEV" ] && { echo "[!] no device found, set NOH_DEVICE=<serial>"; exit 1; }
echo "[*] pushing to $DEV:/data/local/tmp/magisk-adb/ ..."
adb -s "$DEV" shell 'mkdir -p /data/local/tmp/magisk-adb'
for f in setup.sh magisk magiskpolicy magiskboot magiskinit busybox; do
  adb -s "$DEV" push "$PAYLOAD/$f" "/data/local/tmp/magisk-adb/$f" >/dev/null
  echo "    pushed $f"
done
adb -s "$DEV" shell 'chmod 755 /data/local/tmp/magisk-adb/*'
echo "[*] done. The recovery chain will use this payload."
