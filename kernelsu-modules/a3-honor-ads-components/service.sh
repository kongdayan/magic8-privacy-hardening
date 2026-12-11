#!/system/bin/sh
# a3-honor-ads-components — 禁用荣耀 adsdk 及系统应用内嵌第三方广告 SDK 组件
#
# 清单：targets.txt  每行 <package>/<component>，支持空行与 # 注释。
# apply  = pm disable --user 0（禁用广告组件）
# restore = pm enable  --user 0（原样恢复）

MODDIR="${0%/*}"; [ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/a3-honor-ads-components"
LOG=/data/local/tmp/a3-honor-ads-components.log
log(){ echo "[$(date '+%F %T')] $*" >> "$LOG"; }

STATE=$(cat "$MODDIR/state" 2>/dev/null); [ -z "$STATE" ] && STATE=apply
TG="$MODDIR/targets.txt"

[ -f "$TG" ] || { log "FATAL missing $TG"; echo "missing targets.txt"; exit 1; }

if [ "$STATE" = restore ]; then VERB=enable; else VERB=disable; fi

# 注意：pm/cmd 会把 stdin 当输入，循环里每条 pm 都必须 </dev/null（见 docs/02 Gotcha 1）
OK=0; MISS=0; FAIL=0; TOTAL=0
while read -r c; do
  [ -z "$c" ] && continue
  case "$c" in \#*) continue ;; esac
  TOTAL=$((TOTAL+1))
  OUT=$(pm "$VERB" --user 0 "$c" </dev/null 2>&1); RC=$?
  if [ $RC -eq 0 ]; then
    OK=$((OK+1))
  elif echo "$OUT" | grep -qiE 'unknown (component|package)'; then
    # 组件/包不存在：记录并跳过，不再当作已处理
    MISS=$((MISS+1)); log "MISS not-exists $c"
  else
    FAIL=$((FAIL+1)); log "FAIL $c rc=$RC out=$OUT"
  fi
done < "$TG"

log "done state=$STATE total=$TOTAL ok=$OK miss=$MISS fail=$FAIL"
echo "state=$STATE total=$TOTAL ok=$OK miss=$MISS fail=$FAIL"
