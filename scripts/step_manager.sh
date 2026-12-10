#!/system/bin/sh
LOG=/data/local/tmp/step_manager.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }

log "=== manager install $(date) uid=$(id -u) ==="
log "[1] pm install -r -d --user 0 (HarmonyOS needs -d to bypass version check)"
pm install -r -d --user 0 /data/local/tmp/manager.apk 2>&1 | tee -a "$LOG"
log "[2] packages"
pm list packages 2>/dev/null | grep -iE 'vector|matrix|lsposed' | tee -a "$LOG"
log "[3] grant runtime perms manually"
for p in org.matrix.vector.manager org.lsposed.manager; do
  pm grant $p android.permission.POST_NOTIFICATIONS 2>/dev/null
  pm grant $p android.permission.READ_EXTERNAL_STORAGE 2>/dev/null
done
log "=== DONE ==="
