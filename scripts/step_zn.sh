#!/system/bin/sh
M=/debug_ramdisk/magisk
LOG=/data/local/tmp/step_zn.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }

log "=== ZN install $(date) uid=$(id -u) ==="
log "[0] kill stale magiskd (keep newest)"
for p in $(pidof magiskd); do log "  magiskd pid=$p"; done

log "[1] clean old module state"
rm -rf /data/adb/modules/zygisksu /data/adb/modules_update/zygisksu /data/adb/modules/zn_magisk_compat

log "[2] magisk --install-module zygisknext.zip"
cd /data/local/tmp
BOOTMODE=true $M --install-module zygisknext.zip 2>&1 | tee -a "$LOG"
log "  install rc=$?"

log "[3] modules_update contents"
ls -la /data/adb/modules_update/ 2>&1 | tee -a "$LOG"

log "[4] cp zygisksu -> modules, rm disable"
cp -rf /data/adb/modules_update/zygisksu /data/adb/modules/ 2>&1 | tee -a "$LOG"
rm -f /data/adb/modules/zygisksu/disable
cat /data/adb/modules/zygisksu/module.prop 2>/dev/null | tee -a "$LOG"

log "[5] modules now"
ls -la /data/adb/modules/ 2>&1 | tee -a "$LOG"
log "=== DONE ==="
