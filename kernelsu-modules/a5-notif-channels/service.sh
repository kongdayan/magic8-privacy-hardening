#!/system/bin/sh
# a5-notif-channels — 按 channel 封禁营销通知
#
# 清单：channels.tsv  pkg <TAB> channelId <TAB> 原始importance <TAB> 显示名

MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a5-notif-channels"
LOG=/data/local/tmp/a5-notif-channels.log
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

STATE=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$STATE" ] && STATE=apply
DEX="$MODDIR/ch.dex"
TSV="$MODDIR/channels.tsv"

[ -f "$DEX" ] || { log "FATAL missing $DEX"; echo "missing ch.dex"; exit 1; }
[ -f "$TSV" ] || { log "FATAL missing $TSV"; echo "missing channels.tsv"; exit 1; }
command -v app_process >/dev/null 2>&1 || { log "FATAL no app_process"; echo "no app_process"; exit 1; }

# 提权时机不固定，等通知服务就绪
i=0
while [ $i -lt 30 ]; do
  service check notification </dev/null 2>/dev/null | grep -q found && break
  i=$((i+1)); sleep 2
done
[ "$i" -ge 30 ] && log "WARN notification service not ready after 60s"

# 注意：app_process / cmd 会把 stdin 当输入，循环里必须 </dev/null
run(){ CLASSPATH="$DEX" app_process /system/bin Ch "$@" </dev/null 2>&1 | tail -1; }

# 包名 -> user 0 uid：紧跟 a3 批量 pm disable 后 package 服务可能繁忙，重试最多 5 次
PMAP=/data/local/tmp/.a5-pmap
build_pmap() {
  r=0
  while [ $r -lt 5 ]; do
    cmd package list packages -U --user 0 </dev/null 2>/dev/null \
      | sed 's/^package:\([^ ]*\) uid:\(.*\)$/\1\t\2/' > "$PMAP"
    [ -s "$PMAP" ] && return 0
    r=$((r+1)); sleep 2
  done
  return 1
}
build_pmap || log "WARN pmap empty after 5 retries, falling back to dumpsys"

uid_of() {
  u=$(awk -v p="$1" -F'\t' '$1==p{print $2; exit}' "$PMAP" 2>/dev/null)
  if [ -z "$u" ]; then
    u=$(dumpsys package "$1" </dev/null 2>/dev/null | sed -n 's/.*[[:space:]]uid=\([0-9][0-9]*\).*/\1/p' | head -1)
  fi
  echo "$u"
}

log "begin state=$STATE"
OK=0; MISS=0; FAIL=0; SKIP=0
IFS=$(printf '\t')
while read -r pkg cid orig name; do
  [ -z "$pkg" ] && continue
  case "$pkg" in \#*) continue ;; esac
  U=$(uid_of "$pkg")
  if [ -z "$U" ]; then SKIP=$((SKIP+1)); log "SKIP not-installed $pkg"; continue; fi
  if [ "$STATE" = restore ]; then WANT=${orig:-3}; else WANT=0; fi
  R=$(run "$pkg" "$U" "$WANT" "$cid" "$name")
  case "$R" in
    OK*)      OK=$((OK+1)) ;;
    MISSING*) MISS=$((MISS+1)); log "MISS not-created $pkg/$cid" ;;
    *)        FAIL=$((FAIL+1)); log "FAIL $pkg/$cid want=$WANT got=$R" ;;
  esac
done < "$TSV"
unset IFS

log "done state=$STATE ok=$OK miss=$MISS fail=$FAIL skip=$SKIP"
echo "state=$STATE ok=$OK miss=$MISS fail=$FAIL skip=$SKIP"
