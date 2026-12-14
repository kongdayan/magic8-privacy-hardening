#!/system/bin/sh
# a6-antifraud-off — bounded drift re-check for keys.txt (apply only).
# Launched detached by service.sh; pidfile-guarded; exits on restore.
# Bounded schedule: +2m, +10m, +30m, +2h, then exit. Per-check cost = settings get.
#   args: MODDIR LOG PIDFILE
MD="${1:?}"; LOG="${2:?}"; PF="${3:?}"

# settings/cmd 会把 stdin 当请求体，这里全部 </dev/null
sget(){ settings get "$1" "$2" </dev/null 2>/dev/null | head -1 | tr -d '\r\n'; }
sput(){ settings put "$1" "$2" "$3" </dev/null >/dev/null 2>&1; }

echo $$ > "$PF"
trap 'rm -f "$PF"' EXIT

for d in 120 600 1800 7200; do
  sleep "$d"
  [ "$(cat "$MD/state" 2>/dev/null)" != apply ] && break
  while read -r ns k v; do
    [ -z "$ns" ] && continue
    case "$ns" in \#*) continue ;; esac
    got="$(sget "$ns" "$k")"
    [ "$got" = "$v" ] && continue
    sput "$ns" "$k" "$v"
    now="$(sget "$ns" "$k")"
    if [ "$now" = "$v" ]; then
      echo "[$(date '+%F %T')] DRIFT $ns/$k got=$got -> fixed" >> "$LOG"
    else
      echo "[$(date '+%F %T')] DRIFT $ns/$k got=$got -> failed(got=$now)" >> "$LOG"
    fi
  done < "$MD/keys.txt"
done
