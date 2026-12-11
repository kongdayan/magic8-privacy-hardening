#!/system/bin/sh
# Action 按钮：apply（关闭反诈检测链路） <-> restore（恢复）
MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a6-antifraud-off"
LOG=/data/local/tmp/a6-antifraud-off.log
PIDFILE=/data/local/tmp/a6-antifraud-off.drift.pid
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

CUR=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$CUR" ] && CUR=apply
if [ "$CUR" = apply ]; then NEW=restore; else NEW=apply; fi

# 切状态前先杀掉漂移复查进程，避免它在新状态里把键写回
if [ -f "$PIDFILE" ]; then
  p=$(cat "$PIDFILE" 2>/dev/null)
  [ -n "$p" ] && { kill "$p" 2>/dev/null; pkill -P "$p" 2>/dev/null; }
  rm -f "$PIDFILE"
fi

echo "$NEW" > "$MODDIR/state"
sh "$MODDIR/service.sh"

g(){ settings get "$1" "$2" </dev/null 2>/dev/null | tr -d '\r\n'; }
echo "hsm.policy.status=$(g system hsm.policy.status)"
echo "ai_face_call_detect_switch=$(g secure ai_face_call_detect_switch)"
echo "anti_fraud_super_protect_status=$(g secure anti_fraud_super_protect_status)"
echo "state=$NEW"
