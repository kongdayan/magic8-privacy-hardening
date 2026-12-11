#!/system/bin/sh
# a6-antifraud-off — 关闭反诈/杀毒检测链路
#
# apply：冻结 securitypluginbase（pkgs.txt）＋禁用反诈/杀毒后台服务与配置接收器
#        （components.txt）＋写反诈相关开关（keys.txt），并启动有界漂移复查。
# restore：全部还原（解冻包、恢复组件、把 keys.txt 里每个键写回 1）。

MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a6-antifraud-off"
LOG=/data/local/tmp/a6-antifraud-off.log
PIDFILE=/data/local/tmp/a6-antifraud-off.drift.pid
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

STATE=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$STATE" ] && STATE=apply

# 注意：settings/cmd/pm 会把 stdin 当请求体，在 while read < file 循环里必须 </dev/null
sget(){ settings get "$1" "$2" </dev/null 2>/dev/null | head -1 | tr -d '\r\n'; }
sput(){ settings put "$1" "$2" "$3" </dev/null >/dev/null 2>&1; }

# 杀掉残留的有界漂移复查进程（服务脚本可能被直接以 restore 调用）
killdrift(){
  [ -f "$PIDFILE" ] || return 0
  p=$(cat "$PIDFILE" 2>/dev/null)
  [ -n "$p" ] && { kill "$p" 2>/dev/null; pkill -P "$p" 2>/dev/null; }
  rm -f "$PIDFILE"
}

log "begin state=$STATE"
if [ "$STATE" = restore ]; then
  killdrift
  while read -r p; do
    [ -z "$p" ] && continue
    pm enable "$p" </dev/null >/dev/null 2>&1
  done < "$MODDIR/pkgs.txt"
  C=0
  while read -r c; do
    [ -z "$c" ] && continue
  case "$c" in \#*) continue ;; esac
    pm enable --user 0 "$c" </dev/null >/dev/null 2>&1
    C=$((C+1))
  done < "$MODDIR/components.txt"
  while read -r ns k v; do
    [ -z "$ns" ] && continue
    case "$ns" in \#*) continue ;; esac
    sput "$ns" "$k" 1
  done < "$MODDIR/keys.txt"
  log "done state=restore components=$C"
  exit 0
fi

P=0
while read -r p; do
  [ -z "$p" ] && continue
  pm disable-user --user 0 "$p" </dev/null >/dev/null 2>&1
  am force-stop "$p" </dev/null >/dev/null 2>&1
  P=$((P+1))
done < "$MODDIR/pkgs.txt"

C=0
while read -r c; do
  [ -z "$c" ] && continue
  case "$c" in \#*) continue ;; esac
  pm disable --user 0 "$c" </dev/null >/dev/null 2>&1
  C=$((C+1))
done < "$MODDIR/components.txt"

F=0
while read -r ns k v; do
  [ -z "$ns" ] && continue
  case "$ns" in \#*) continue ;; esac
  [ "$(sget "$ns" "$k")" = "$v" ] && continue
  ok=0; i=0
  while [ $i -lt 5 ]; do
    sput "$ns" "$k" "$v"
    [ "$(sget "$ns" "$k")" = "$v" ] && { ok=1; break; }
    i=$((i+1)); sleep 1
  done
  [ $ok -eq 0 ] && { log "REBOUND $ns/$k want=$v got=$(sget "$ns" "$k")"; F=$((F+1)); }
done < "$MODDIR/keys.txt"

log "done state=apply pkgs=$P components=$C rebound=$F"

# 启动有界漂移复查（pidfile 防重复；setsid 彻底脱离，避免随 runner 一起被回收）
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null; then
  log "driftwatch already running pid=$(cat "$PIDFILE")"
else
  rm -f "$PIDFILE"
  setsid sh "$MODDIR/driftwatch.sh" "$MODDIR" "$LOG" "$PIDFILE" </dev/null >/dev/null 2>&1 &
  log "driftwatch started"
fi
