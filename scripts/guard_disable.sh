#!/system/bin/sh
# Emergency guard: disable ZN + Vector after repeated recovery failures,
# so a bad injection cannot drive the phone into a reboot loop.
# Run via native su (needs magiskd up).
M=/debug_ramdisk/magisk
echo "=== guard_disable $(date) ==="
touch /data/adb/modules/zygisksu/disable 2>/dev/null
touch /data/adb/modules/zygisk_vector/disable 2>/dev/null
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',0)" 2>/dev/null
echo "disabled: $(ls -d /data/adb/modules/zygisksu/disable /data/adb/modules/zygisk_vector/disable 2>/dev/null | tr '\n' ' ')"
echo "zygisk=$( $M --sqlite "SELECT value FROM settings WHERE key='zygisk'" 2>/dev/null )"
