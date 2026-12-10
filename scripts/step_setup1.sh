#!/system/bin/sh
M=/debug_ramdisk/magisk
LOG=/data/local/tmp/step_setup1.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }

log "=== setup pass1 $(date) uid=$(id -u) ==="
log "[1] ensure zygisk=0"
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',0)" 2>&1 | tee -a "$LOG"
$M --sqlite "SELECT key,value FROM settings WHERE key='zygisk'" 2>&1 | tee -a "$LOG"

log "[2] FORCE setup up (start magiskd + mount modules)"
cd /data/local/tmp/magisk-adb
FORCE=1 sh setup.sh up 2>&1 | tee -a "$LOG"

log "[3] status"
sleep 3
log "  magiskd=$(pidof magiskd) zygote64=$(pidof zygote64)"
log "  native su: $(/debug_ramdisk/su -c 'id -u')"
log "  modules: $(ls /data/adb/modules/ 2>/dev/null | tr '\n' ' ')"
log "=== DONE ==="
