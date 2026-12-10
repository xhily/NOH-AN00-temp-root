#!/system/bin/sh
M=/debug_ramdisk/magisk
LOG=/data/local/tmp/step_vector.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }

log "=== Vector install $(date) uid=$(id -u) ==="
log "[1] clean old vector state"
rm -rf /data/adb/modules/zygisk_vector /data/adb/modules_update/zygisk_vector

log "[2] magisk --install-module vector.zip"
cd /data/local/tmp
BOOTMODE=true $M --install-module vector.zip 2>&1 | tee -a "$LOG"
log "  install rc=$?"

log "[3] cp -> modules, rm disable"
cp -rf /data/adb/modules_update/zygisk_vector /data/adb/modules/ 2>&1 | tee -a "$LOG"
rm -f /data/adb/modules/zygisk_vector/disable
cat /data/adb/modules/zygisk_vector/module.prop 2>/dev/null | tee -a "$LOG"

log "[4] FORCE setup up (reboot zygote -> ZN loads vector .so)"
cd /data/local/tmp/magisk-adb
FORCE=1 sh setup.sh up 2>&1 | tee -a "$LOG"

log "[5] status after setup"
sleep 5
log "  magiskd=$(pidof magiskd) zygote64=$(pidof zygote64 | cut -d' ' -f1)"
log "  vector .so in zygote maps: $(grep -c zygisk_vector /proc/$(pidof zygote64 | cut -d' ' -f1)/maps 2>/dev/null)"
log "=== DONE ==="
