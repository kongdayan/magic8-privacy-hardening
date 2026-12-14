#!/system/bin/sh
# KernelSU late_start service; temporary-root late-load may run this after boot.
MODDIR=$(cd "$(dirname "$0")" && pwd)
[ -f /data/adb/a8-telemetry-control/boot-enabled ] || exit 0
[ "$(id -u)" = 0 ] || exit 1
COUNT=0
while [ "$(getprop sys.boot_completed)" != 1 ]; do
    [ "$COUNT" -lt 60 ] || exit 1
    sleep 2
    COUNT=$((COUNT + 1))
done
exec sh "$MODDIR/ctl.sh" apply
