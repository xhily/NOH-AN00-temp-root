#!/usr/bin/env bash
#####################################################################
# deploy.sh — push all device-side payloads to the phone over adb.
# Run this once per firmware install (payloads survive reboot in
# /data/local/tmp but are NOT in system partitions).
#
# Usage:
#   bash scripts/deploy.sh                 # deploy everything
#   NOH_DEVICE=<serial> bash scripts/deploy.sh   # pin a specific device
#####################################################################
set -e
export MSYS_NO_PATHCONV=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEV="${NOH_DEVICE:-$(adb devices 2>/dev/null | awk '$2=="device" && $1 !~ /^emulator-/ {print $1; exit}')}"
[ -z "$DEV" ] && { echo "[!] no device found, connect via USB or set NOH_DEVICE=<serial>"; exit 1; }

R=/data/local/tmp
echo "[*] device: $DEV"

echo "[1/5] exploit so + target.conf ..."
adb -s "$DEV" push "$ROOT/exploit/build/NOH-AN00/bin/cve-2026-43499" "$R/noh420-cve.so" >/dev/null
adb -s "$DEV" push "$ROOT/exploit/target.conf" "$R/target.conf" >/dev/null
echo "    noh420-cve.so + target.conf"

echo "[2/5] su wrapper + device scripts ..."
adb -s "$DEV" push "$ROOT/scripts/su" "$R/su" >/dev/null
for s in probe_stack.sh probe_inject.sh guard_disable.sh step_zn.sh step_setup1.sh \
         step_vector.sh step_vectord.sh step_manager.sh; do
  adb -s "$DEV" push "$ROOT/scripts/$s" "$R/$s" >/dev/null
done
adb -s "$DEV" shell "chmod 755 $R/su $R/*.sh"
echo "    su + 8 step/probe scripts"

echo "[3/5] Magisk payload (download if missing) ..."
if [ ! -f "$ROOT/magisk-payload/magisk" ]; then
  bash "$ROOT/scripts/prepare_magisk.sh"
else
  adb -s "$DEV" shell "mkdir -p $R/magisk-adb"
  for f in setup.sh magisk magiskpolicy magiskboot magiskinit busybox; do
    adb -s "$DEV" push "$ROOT/magisk-payload/$f" "$R/magisk-adb/$f" >/dev/null
  done
  adb -s "$DEV" shell "chmod 755 $R/magisk-adb/*"
  echo "    magisk-adb payload"
fi

echo "[4/5] Zygisk modules + manager ..."
adb -s "$DEV" push "$ROOT/modules/zygisknext.zip" "$R/zygisknext.zip" >/dev/null
adb -s "$DEV" push "$ROOT/modules/vector.zip" "$R/vector.zip" >/dev/null
adb -s "$DEV" push "$ROOT/modules/manager.apk" "$R/manager.apk" >/dev/null
echo "    zygisknext.zip + vector.zip + manager.apk"

echo "[5/5] verify ..."
adb -s "$DEV" shell "ls -lh $R/noh420-cve.so $R/target.conf $R/su $R/zygisknext.zip $R/vector.zip $R/manager.apk; echo '--- magisk-adb ---'; ls $R/magisk-adb/ 2>/dev/null"

echo ""
echo "[*] deploy complete. Next: run 'bash scripts/retry_root.sh 8' for manual root,"
echo "    or 'powershell -File scripts/autoroot.ps1 -Once' for the full auto chain."
