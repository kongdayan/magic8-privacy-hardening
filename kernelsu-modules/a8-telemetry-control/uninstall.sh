#!/system/bin/sh
# Uninstall is not restoration. Keep external snapshots for a later explicit restore.
DATA=/data/adb/a8-telemetry-control
if [ -d "$DATA" ] && [ ! -L "$DATA" ]; then
    rm -f "$DATA/boot-enabled"
    printf '%s\n' 'Module removed: package state unchanged; snapshots retained. Reinstall and explicitly restore.' >> "$DATA/events.log"
fi
