#!/system/bin/sh
# Runs via native su. Prints machine-readable key=value lines for watcher.
z=$(pidof zygote64 | cut -d' ' -f1)
echo "R=$(id -u)"
echo "M=$(pidof magiskd | cut -d' ' -f1)"
echo "V=$(pidof vectord | cut -d' ' -f1)"
echo "L=$(grep -c libzygisk /proc/$z/maps 2>/dev/null)"
echo "X=$(grep -c zygisk_vector /proc/$z/maps 2>/dev/null)"
echo "B=$(getprop sys.boot_completed)"
