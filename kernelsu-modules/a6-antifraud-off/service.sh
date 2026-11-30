#!/system/bin/sh
MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a6-antifraud-off"
LOG=/data/local/tmp/a6-antifraud-off.log
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

STATE=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$STATE" ] && STATE=apply
sget(){ settings get "$1" "$2" </dev/null 2>/dev/null | head -1 | tr -d '\r\n'; }
sput(){ settings put "$1" "$2" "$3" </dev/null >/dev/null 2>&1; }

log "begin state=$STATE"
if [ "$STATE" = restore ]; then
  while read -r p; do
    [ -z "$p" ] && continue
    pm enable "$p" </dev/null >/dev/null 2>&1
  done < "$MODDIR/pkgs.txt"
  while read -r ns k v; do
    [ -z "$ns" ] && continue
    sput "$ns" "$k" 1
  done < "$MODDIR/keys.txt"
  log "done state=restore"; exit 0
fi

P=0
while read -r p; do
  [ -z "$p" ] && continue
  pm disable-user --user 0 "$p" </dev/null >/dev/null 2>&1
  am force-stop "$p" </dev/null >/dev/null 2>&1
  P=$((P+1))
done < "$MODDIR/pkgs.txt"

F=0
while read -r ns k v; do
  [ -z "$ns" ] && continue
  [ "$(sget "$ns" "$k")" = "$v" ] && continue
  ok=0; i=0
  while [ $i -lt 5 ]; do
    sput "$ns" "$k" "$v"
    [ "$(sget "$ns" "$k")" = "$v" ] && { ok=1; break; }
    i=$((i+1)); sleep 1
  done
  [ $ok -eq 0 ] && { log "REBOUND $ns/$k want=$v got=$(sget "$ns" "$k")"; F=$((F+1)); }
done < "$MODDIR/keys.txt"

log "done state=apply pkgs=$P rebound=$F"
