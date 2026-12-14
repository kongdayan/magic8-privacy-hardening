#!/system/bin/sh
# Manager Action toggles only HONOR/user0 disable+exact restore. Never uninstalls.
MODDIR=$(cd "$(dirname "$0")" && pwd)
exec sh "$MODDIR/ctl.sh" toggle
