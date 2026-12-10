#!/system/bin/sh
# Install Zygisk Next 1.5.3 + Vector v2.2 on NOH-AN00 (HANDOFF 30.3/30.4).
# Requires: root channel via /data/local/tmp/su, Magisk payload in magisk-adb/.
LOG=/data/local/tmp/znv_install.log
: > "$LOG"
log() { echo "$*" | tee -a "$LOG"; }
SU=/data/local/tmp/su
RDIR=/data/local/tmp/magisk-adb
M=/debug_ramdisk/magisk

r() { "$SU" -c "$1"; }

log "=== ZN+Vector install $(date) ==="
log "root check: $(r 'id -u')"

# push modules already done externally: /data/local/tmp/zygisknext.zip, vector.zip
log "[1] install ZN module"
r "cd /data/local/tmp && $M --install-module zygisknext.zip" >> "$LOG" 2>&1
r "cp -rf /data/adb/modules_update/zygisksu /data/adb/modules/ 2>/dev/null; rm -f /data/adb/modules/zygisksu/disable; ls /data/adb/modules/" >> "$LOG" 2>&1

log "[2] first setup up (start magiskd)"
r "cd $RDIR && FORCE=1 sh setup.sh up" >> "$LOG" 2>&1
sleep 3
log "magiskd=$(r 'pidof magiskd')"

log "[3] set zygisk=0 (NOH requirement)"
r "$M --sqlite \"INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',0)\"" >> "$LOG" 2>&1

log "[4] second setup up (start zygiskd, restart zygote for ZN inject)"
r "cd $RDIR && FORCE=1 sh setup.sh up" >> "$LOG" 2>&1
sleep 5
log "zygote64 maps zygisk: $(r 'grep -c libzygisk /proc/$(pidof zygote64)/maps' 2>/dev/null)"

log "[5] install Vector module"
r "cd /data/local/tmp && $M --install-module vector.zip" >> "$LOG" 2>&1
r "cp -rf /data/adb/modules_update/zygisk_vector /data/adb/modules/ 2>/dev/null; rm -f /data/adb/modules/zygisk_vector/disable; ls /data/adb/modules/" >> "$LOG" 2>&1

log "[6] third setup up (ZN loads Vector .so)"
r "cd $RDIR && FORCE=1 sh setup.sh up" >> "$LOG" 2>&1
sleep 5

log "[7] start vectord"
r "cd /data/adb/modules/zygisk_vector && sh ./service.sh" >> "$LOG" 2>&1
sleep 2
log "vectord=$(r 'pidof vectord')"

log "[8] install Vector manager.apk"
# extract manager.apk from vector.zip (done externally to /data/local/tmp/manager.apk)
r "pm install -r -g /data/local/tmp/manager.apk" >> "$LOG" 2>&1
r "pm list packages | grep -i vector" >> "$LOG" 2>&1

log "=== DONE ==="
log "final: magiskd=$(r 'pidof magiskd') vectord=$(r 'pidof vectord')"
log "modules: $(r 'ls /data/adb/modules/')"
