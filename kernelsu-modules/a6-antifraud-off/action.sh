#!/system/bin/sh
MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a6-antifraud-off"

CUR=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$CUR" ] && CUR=apply
if [ "$CUR" = apply ]; then NEW=restore; else NEW=apply; fi
echo "$NEW" > "$MODDIR/state"
sh "$MODDIR/service.sh"
echo "hsm.policy.status=$(settings get system hsm.policy.status </dev/null)"
echo "ai_face_call_detect_switch=$(settings get secure ai_face_call_detect_switch </dev/null)"
echo "state=$NEW"
