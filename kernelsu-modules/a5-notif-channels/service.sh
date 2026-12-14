#!/system/bin/sh
# a5-notif-channels — 按 channel 封禁营销通知
#
# 清单：channels.tsv  pkg <TAB> channelId <TAB> 原始importance <TAB> 显示名
#
# 结果判定不再依赖 helper(ch.dex) 的 stdout（app_process 输出曾整段丢失，导致 ok=0 全 fail）。
# 改为：每次运行缓存一份 dumpsys notification --noredact，调用 helper 前后都回读渠道的
# mImportance，并按 "AppSettings: <pkg> (<uid>)" 段限定范围（同一个 channel id 会出现在多个包，
# 例如 com.hihonor.android.pushagent.LOW.*.pnc 是逐 app 的）。helper 只负责写，不负责报告。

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

# dumpsys 缓存：一次运行只 dump 一次做预检；有改动时在结尾再 dump 一次做回读验证。
DUMP=/data/local/tmp/.a5-notif-dump
dump_now() { dumpsys notification --noredact </dev/null 2>/dev/null > "$DUMP"; }
dump_now

# imp_of pkg uid cid -> 输出 mImportance；渠道不存在 / 已删除时输出 MISSING。
# 只在 "AppSettings: <pkg> (<uid>)" 段内查找，避免同名 channel id 串到别的包（或残留 uid 段）。
imp_of() {
  awk -v pkg="$1" -v uid="$2" -v cid="$3" '
    BEGIN { q = sprintf("%c", 39); out = "MISSING" }
    /^[[:space:]]*AppSettings:/ {
      line = $0
      gsub(/^[[:space:]]*AppSettings:[[:space:]]*/, "", line)
      inse = (index(line, pkg " (") == 1 && index(line, "(" uid ")") > 0) ? 1 : 0
      next
    }
    inse == 1 && /NotificationChannel\{/ && index($0, "mId=" q cid q) > 0 {
      if (index($0, "mDeleted=true") == 0) {
        s = $0
        sub(/.*mImportance=/, "", s)
        sub(/[ ,].*/, "", s)
        out = s
      }
      exit
    }
    END { print out }
  ' "$DUMP"
}

# 调 helper（写操作）。stdout 不作判定依据，结果以 dumpsys 回读为准。
run_dex() {
  CLASSPATH="$DEX" app_process /system/bin Ch "$@" </dev/null >/dev/null 2>&1
}

log "begin state=$STATE"
OK=0; MISS=0; FAIL=0; SKIP=0
PENDING=/data/local/tmp/.a5-pending
: > "$PENDING"

IFS=$(printf '\t')
while read -r pkg cid orig name; do
  [ -z "$pkg" ] && continue
  case "$pkg" in \#*) continue ;; esac
  U=$(uid_of "$pkg")
  if [ -z "$U" ]; then SKIP=$((SKIP+1)); log "SKIP not-installed $pkg"; continue; fi
  if [ "$STATE" = restore ]; then WANT=${orig:-3}; else WANT=0; fi

  CUR=$(imp_of "$pkg" "$U" "$cid")
  # 已在目标 importance：跳过 helper（记录为 ok）
  if [ "$CUR" = "$WANT" ]; then OK=$((OK+1)); continue; fi
  # 渠道尚未创建（或已删除）：无需处理
  if [ "$CUR" = MISSING ]; then MISS=$((MISS+1)); log "MISS not-created $pkg/$cid"; continue; fi

  # 需要改动：先记下，统一调用 helper
  printf '%s\t%s\t%s\t%s\t%s\n' "$pkg" "$U" "$WANT" "$cid" "$name" >> "$PENDING"
done < "$TSV"
unset IFS

if [ -s "$PENDING" ]; then
  IFS=$(printf '\t')
  while read -r pkg U WANT cid name; do
    run_dex "$pkg" "$U" "$WANT" "$cid" "$name"
  done < "$PENDING"
  unset IFS

  # 重新 dump 一次，回读验证 helper 是否真的生效
  dump_now
  IFS=$(printf '\t')
  while read -r pkg U WANT cid name; do
    NEW=$(imp_of "$pkg" "$U" "$cid")
    if [ "$NEW" = "$WANT" ]; then OK=$((OK+1))
    elif [ "$NEW" = MISSING ]; then MISS=$((MISS+1)); log "MISS not-created $pkg/$cid"
    else FAIL=$((FAIL+1)); log "FAIL $pkg/$cid want=$WANT got=$NEW"; fi
  done < "$PENDING"
  unset IFS
fi
rm -f "$PENDING" "$DUMP"   # dump 含通知正文（--noredact），用完即删

log "done state=$STATE ok=$OK miss=$MISS fail=$FAIL skip=$SKIP"
echo "state=$STATE ok=$OK miss=$MISS fail=$FAIL skip=$SKIP"
