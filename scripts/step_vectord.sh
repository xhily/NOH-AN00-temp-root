#!/system/bin/sh
LOG=/data/local/tmp/step_vectord.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }

log "=== vectord + manager $(date) uid=$(id -u) ==="
log "[1] start vectord via service.sh"
cd /data/adb/modules/zygisk_vector
sh ./service.sh 2>&1 | tee -a "$LOG"
sleep 4
log "  vectord=$(pidof vectord)  daemon=$(pidof daemon)"

log "[2] install manager.apk"
pm install -r -g /data/local/tmp/manager.apk 2>&1 | tee -a "$LOG"
log "  packages:"
pm list packages 2>/dev/null | grep -iE 'vector|matrix' | tee -a "$LOG"

log "[3] vector cli status"
if [ -x /data/adb/modules/zygisk_vector/cli ]; then
  /data/adb/modules/zygisk_vector/cli status 2>&1 | tee -a "$LOG"
fi

log "[4] final stack status"
log "  uid=$(id -u) boot_completed=$(getprop sys.boot_completed)"
log "  magiskd=$(pidof magiskd) vectord=$(pidof vectord)"
log "  zygote64=$(pidof zygote64 | cut -d' ' -f1)"
log "  libzygisk in zygote: $(grep -c libzygisk /proc/$(pidof zygote64 | cut -d' ' -f1)/maps 2>/dev/null)"
log "  vector so in zygote: $(grep -c zygisk_vector /proc/$(pidof zygote64 | cut -d' ' -f1)/maps 2>/dev/null)"
log "=== DONE ==="
