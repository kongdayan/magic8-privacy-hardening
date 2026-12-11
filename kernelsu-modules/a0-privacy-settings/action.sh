#!/system/bin/sh
MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a0-privacy-settings"
LOG=/data/local/tmp/a0-privacy-settings.log
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

CUR=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$CUR" ] && CUR=apply
if [ "$CUR" = apply ]; then NEW=restore; else NEW=apply; fi

# 切换前先杀掉可能还在跑的 driftwatch（pidfile），service.sh 会在 apply 时重新拉起
PIDF=/data/local/tmp/a0-privacy-settings.driftwatch.pid
if [ -f "$PIDF" ]; then
  p=$(cat "$PIDF" 2>/dev/null | tr -dc '0-9')
  [ -n "$p" ] && { pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; }
  rm -f "$PIDF"
fi

echo "$NEW" > "$MODDIR/state"
sh "$MODDIR/service.sh"
echo "oaid_limit_state=$(settings get secure oaid_limit_state </dev/null)"
echo "recommendation_switch=$(settings get global recommendation_switch </dev/null)"
echo "RFTrackFlag=$(settings get global RFTrackFlag </dev/null)"
echo "state=$NEW"
