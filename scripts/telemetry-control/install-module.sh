#!/system/bin/sh
# Device-side, explicit directory install of this module only. Does NOT run service/apply.
# Usage after a separately authorized transfer: su -c 'sh install-module.sh MODULE_SOURCE'
set -eu
SOURCE=${1:?Usage: install-module.sh MODULE_SOURCE}
DEST=/data/adb/modules/a8-telemetry-control
[ "$(id -u)" = 0 ] || { echo 'Root required' >&2; exit 1; }
[ -f "$SOURCE/module.prop" ] && [ -f "$SOURCE/helper.dex" ] || { echo 'Incomplete module source' >&2; exit 1; }
grep -qx 'id=a8-telemetry-control' "$SOURCE/module.prop" || { echo 'Wrong module ID' >&2; exit 1; }
[ ! -L "$DEST" ] || { echo 'Refusing symlink destination' >&2; exit 1; }
mkdir -p "$DEST"
# Fixed asset list: do not copy arbitrary state, upgrade markers, or other modules.
for ASSET in module.prop targets.tsv helper.dex backend.sh package-command.sh ctl.sh action.sh service.sh uninstall.sh customize.sh README.md THIRD_PARTY_NOTICES.md LICENSE.TelemetryCleaner LICENSE; do
    [ -f "$SOURCE/$ASSET" ] && [ ! -L "$SOURCE/$ASSET" ] || { echo "Missing/unsafe asset $ASSET" >&2; exit 1; }
done
for ASSET in module.prop targets.tsv helper.dex backend.sh package-command.sh ctl.sh action.sh service.sh uninstall.sh customize.sh README.md THIRD_PARTY_NOTICES.md LICENSE.TelemetryCleaner LICENSE; do
    cp "$SOURCE/$ASSET" "$DEST/$ASSET"
    chmod 644 "$DEST/$ASSET"
done
chmod 755 "$DEST"/*.sh
# In particular: don't clear disable/remove, don't overwrite external snapshots, don't execute hooks.
echo 'Installed a8-telemetry-control assets only; package state unchanged; existing disable marker preserved.'
echo 'Action applies/restores HONOR user0. ctl.sh status shows the current state.'
