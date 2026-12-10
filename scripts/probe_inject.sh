#!/system/bin/sh
z=$(pidof zygote64 | cut -d' ' -f1)
echo "L=$(grep -c libzygisk /proc/$z/maps 2>/dev/null)"
echo "X=$(grep -c zygisk_vector /proc/$z/maps 2>/dev/null)"
