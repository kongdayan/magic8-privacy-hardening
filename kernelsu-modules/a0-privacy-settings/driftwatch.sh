#!/system/bin/sh
# driftwatch.sh — bounded drift re-check for settings-based KernelSU modules.
#
# Detached from service.sh (apply state). Re-verifies every key in keys.txt at
# +2m / +10m / +30m / +2h, re-applying only keys that drifted, then exits.
# Bounded by design (panic history: avoid long-lived root processes / frequent
# root children): 4 checks total, one `settings get` per key per check.
#
# Usage:  sh driftwatch.sh <MODDIR> [hardcoded_ns hardcoded_key]
#   arg2+arg3  mark one ns/key as system-hardcoded: its value is logged once at
#              start and it is NEVER re-applied (e.g. global/network_recommendations_enabled).
#
# Exit contract:
#   - exits when state becomes restore (checked before each pass)
#   - killed by action.sh on toggle (SIGTERM -> trap -> cleanup)
#   - pidfile prevents duplicate watchers if service.sh runs again

MODDIR="${1:-${0%/*}}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/unknown"
MODID=$(basename "$MODDIR")
LOG="${DW_LOG:-/data/local/tmp/${MODID}.log}"
PIDF="${DW_PIDF:-/data/local/tmp/${MODID}.driftwatch.pid}"
HCN="${2:-}"    # hardcoded namespace (optional)
HCK="${3:-}"    # hardcoded key (optional)
SCHED="120 480 1200 5400"    # sleep seconds between checks: +2m, +10m, +30m, +2h

log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

# 注意：settings/cmd 会把 stdin 当成请求体，在 while read < file 循环里必须 </dev/null
sget(){ settings get "$1" "$2" </dev/null 2>/dev/null | head -1 | tr -d '\r\n'; }
sput(){ settings put "$1" "$2" "$3" </dev/null >/dev/null 2>&1; }

# pidfile is ours and the process is really a driftwatch (guards pid reuse)
alive(){
  [ -n "$1" ] || return 1
  kill -0 "$1" 2>/dev/null || return 1
  tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null | grep -q driftwatch
}

# only remove the pidfile if it still holds our own pid (avoids racing a
# freshly-started watcher when action.sh kills an old one)
cleanup(){ [ -f "$PIDF" ] && [ "$(cat "$PIDF" 2>/dev/null)" = "$$" ] && rm -f "$PIDF"; }
trap cleanup 0
trap 'exit 143' 15
trap 'exit 130' 2

# --- one-time dedup via pidfile ---
if [ -f "$PIDF" ]; then
  old=$(cat "$PIDF" 2>/dev/null | tr -dc '0-9')
  if alive "$old"; then
    log "driftwatch skip: already running pid=$old"
    exit 0
  fi
  rm -f "$PIDF"
fi
echo $$ > "$PIDF"

if [ -n "$HCN" ] && [ -n "$HCK" ]; then
  log "driftwatch begin pid=$$ hardcoded $HCN/$HCK=$(sget "$HCN" "$HCK")"
else
  log "driftwatch begin pid=$$"
fi

fixed=0; failed=0; checks=0
for s in $SCHED; do
  sleep "$s"
  st=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$st" ] && st=apply
  if [ "$st" != apply ]; then
    log "driftwatch exit state=$st checks=$checks fixed=$fixed failed=$failed"
    exit 0
  fi
  checks=$((checks+1))
  while read -r ns k v; do
    [ -z "$ns" ] && continue
    case "$ns" in \#*) continue ;; esac
    # skip the hardcoded key (logged once at begin, never re-applied)
    [ -n "$HCN" ] && [ -n "$HCK" ] && [ "$ns" = "$HCN" ] && [ "$k" = "$HCK" ] && continue
    cur=$(sget "$ns" "$k")
    [ "$cur" = "$v" ] && continue
    # drifted -> re-apply with a small bounded retry (3 tries)
    ok=0; i=0
    while [ $i -lt 3 ]; do
      sput "$ns" "$k" "$v"
      [ "$(sget "$ns" "$k")" = "$v" ] && { ok=1; break; }
      i=$((i+1)); sleep 1
    done
    if [ $ok -eq 1 ]; then
      log "DRIFT $ns/$k got=$cur -> fixed (check $checks)"
      fixed=$((fixed+1))
    else
      log "DRIFT $ns/$k got=$cur -> failed got=$(sget "$ns" "$k") (check $checks)"
      failed=$((failed+1))
    fi
  done < "$MODDIR/keys.txt"
  # MagicOS 11 OAID 限制态语义：仅空串 "" 为限制态（不在 keys.txt 中）；
  # 禁止删除或清空 secure/oaid，以免触发 com.hihonor.id 重建并写回 false。
  cur_oaid=$(sget secure oaid_limit_state)
  if [ "$cur_oaid" != "" ] && [ "$cur_oaid" != "null" ]; then
    ok=0; i=0
    while [ $i -lt 3 ]; do
      sput secure oaid_limit_state ""
      [ "$(sget secure oaid_limit_state)" = "" ] && { ok=1; break; }
      i=$((i+1)); sleep 1
    done
    if [ $ok -eq 1 ]; then
      log "DRIFT secure/oaid_limit_state got=$cur_oaid -> fixed (check $checks)"
      fixed=$((fixed+1))
    else
      log "DRIFT secure/oaid_limit_state got=$cur_oaid -> failed got=$(sget secure oaid_limit_state) (check $checks)"
      failed=$((failed+1))
    fi
  fi
done
log "driftwatch done checks=$checks fixed=$fixed failed=$failed"
exit 0
