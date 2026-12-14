#!/system/bin/sh
# A strict, local-only transaction controller. Config/state are never sourced.
set -u
MODDIR=$(cd "$(dirname "$0")" && pwd)
DATA=/data/adb/a8-telemetry-control
BACKEND="$MODDIR/backend.sh"
TAB=$(printf '\t')
umask 077
usage() {
    echo 'Usage: ctl.sh status|apply|restore [--package EXACT | --group GROUP] [--user ID]'
    echo '       ctl.sh uninstall-user --package EXACT --user ID --allow-system-uninstall'
    echo '       ctl.sh restore-install --package EXACT [--user ID]'
    echo '       ctl.sh enable-boot|disable-boot|toggle'
    echo 'Default: HONOR group, user 0. toggle is Action-only apply/restore; boot is independently opt-in.'
}
log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" | tee -a "$DATA/events.log"; }
fail() { log "ERROR $*"; exit 1; }
[ "$(id -u)" = 0 ] || { echo 'Root required' >&2; exit 1; }
[ ! -L "$DATA" ] || { echo 'Refusing symlink state directory' >&2; exit 1; }
mkdir -p "$DATA" || exit 1
[ "$(stat -c %u "$DATA")" = 0 ] || { echo 'State directory must belong to root' >&2; exit 1; }
chmod 700 "$DATA" || exit 1
mkdir "$DATA/lock" 2>/dev/null || { echo 'Another operation is running (or stale lock; see README)' >&2; exit 1; }
trap 'exit 130' INT TERM HUP
printf '%s\n' "$$" > "$DATA/lock/pid"
# Remove the lock pid before rmdir, including interrupted operations.
trap 'rm -f "$DATA/tmp" "$DATA/query" "$DATA/lock/pid"; rmdir "$DATA/lock"' EXIT
OP=${1:-status}
[ "$#" -eq 0 ] || shift
USER_ID=0 GROUP=HONOR PACKAGE= ALLOW=0 EXPLICIT_GROUP=0 EXPLICIT_USER=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --package) [ "$#" -ge 2 ] || fail 'Missing package'; [ -z "$PACKAGE" ] || fail 'Duplicate package'; PACKAGE=$2; shift 2 ;;
        --group) [ "$#" -ge 2 ] || fail 'Missing group'; [ "$EXPLICIT_GROUP" = 0 ] || fail 'Duplicate group'; GROUP=$2; EXPLICIT_GROUP=1; shift 2 ;;
        --user) [ "$#" -ge 2 ] || fail 'Missing user'; [ "$EXPLICIT_USER" = 0 ] || fail 'Duplicate user'; USER_ID=$2; EXPLICIT_USER=1; shift 2 ;;
        --allow-system-uninstall) ALLOW=1; shift ;;
        *) usage; fail "Unknown argument: $1" ;;
    esac
done
case "$USER_ID" in ''|*[!0-9]*) fail 'User must be a numeric ID' ;; esac
# Canonical decimal representation prevents duplicate journals such as 00 vs 0.
USER_ID=$(printf '%s\n' "$USER_ID" | sed 's/^0*//'); USER_ID=${USER_ID:-0}
[ ${#USER_ID} -le 8 ] || fail 'User ID out of range'
[ -z "$PACKAGE" ] || [ "$EXPLICIT_GROUP" = 0 ] || fail 'Choose package OR group'
case "$OP" in status|apply|restore|uninstall-user|restore-install|toggle|enable-boot|disable-boot) ;; *) usage; fail 'Unsupported command' ;; esac
if [ "$OP" != uninstall-user ]; then [ "$ALLOW" = 0 ] || fail 'Uninstall flags require uninstall-user'; fi
case "$OP" in
    enable-boot|disable-boot|toggle)
        [ -z "$PACKAGE" ] && [ "$EXPLICIT_GROUP$EXPLICIT_USER" = 00 ] || fail 'This command only accepts the default selection'
        ;;
esac
case "$OP" in
    enable-boot) : > "$DATA/boot-enabled"; log 'Boot/late-load apply enabled: HONOR user0 only'; exit 0 ;;
    disable-boot) rm -f "$DATA/boot-enabled"; log 'Boot/late-load apply disabled (package state unchanged)'; exit 0 ;;
    uninstall-user|restore-install)
        [ -n "$PACKAGE" ] && [ "$EXPLICIT_GROUP" = 0 ] || fail 'Installation changes require a single --package'
        [ "$OP" != uninstall-user ] || [ "$EXPLICIT_USER" = 1 ] || fail 'uninstall-user requires explicit --user'
        ;;
esac
# Compiled helper independently checks this same exact list. No prefixes or custom entries.
allowed() {
    case "$1" in
        com.mobiletools.systemhelper|com.oppo.ctautoregist|com.coloros.regservice|com.oplus.olc|com.xiaomi.registration|com.miui.dmregservice|com.xiaomi.security.onetrack|com.miui.misightservice|com.miui.analytics|com.vivo.devicereg|com.huawei.android.UEInfoCheck|com.huawei.android.AutoRegSms|com.huawei.regservice|com.hihonor.android.UEInfoCheck|com.hihonor.android.AutoRegSms|com.hihonor.regservice|com.meizu.regservice|cn.nubia.register) return 0 ;;
        *) return 1 ;;
    esac
}
if [ -n "$PACKAGE" ]; then
    allowed "$PACKAGE" || fail 'Package outside exact allowlist (core packages are protected)'
    SELECTED=$PACKAGE
else
    case "$GROUP" in CROSS_VENDOR|COLOR_OS|XIAOMI|VIVO|HUAWEI|HONOR|FLYME|NUBIA|ALL) ;; *) fail 'Unknown group' ;; esac
    SELECTED=$(awk -F '\t' -v g="$GROUP" '$0 !~ /^#/ && (g=="ALL" || $1==g) {print $2}' "$MODDIR/targets.tsv")
    [ -n "$SELECTED" ] || fail 'Empty group'
fi
if [ "$OP" = toggle ]; then
    OP=apply
    for PKG in $SELECTED; do
        JOURNAL="$DATA/$USER_ID.$PKG.journal"
        if [ -f "$JOURNAL" ] && awk -F '\t' '$1=="disable" && ($2=="pending" || $2=="active" || $2=="restoring") {found=1} END {exit !found}' "$JOURNAL"; then OP=restore; fi
    done
fi
ERRORS=0
# Output schema: serial installed hidden rawEnabled identitySHA256 uid system versionCode.
valid_row() {
    awk -F '\t' 'NF!=8 {exit 1} $1 !~ /^[0-9]+$/ || $2 !~ /^[01]$/ || $3 !~ /^[01]$/ || $4 !~ /^[0-4]$/ || length($5)!=64 || $5 ~ /[^0-9a-f]/ || $6 !~ /^[0-9]+$/ || $7 !~ /^[01]$/ || $8 !~ /^[0-9]+$/ {exit 1} END {if(NR!=1) exit 1}' "$1"
}
query() {
    if ! sh "$BACKEND" inspect "$PKG" "$USER_ID" > "$DATA/query" 2>> "$DATA/events.log" </dev/null; then log "FAILED inspect user=$USER_ID package=$PKG; no write"; return 1; fi
    valid_row "$DATA/query" || { log "FAILED incomplete state user=$USER_ID package=$PKG"; return 1; }
    IFS="$TAB" read -r SERIAL INSTALLED HIDDEN ENABLED IDENTITY UID_VALUE SYSTEM VERSION < "$DATA/query"
}
atomic_journal() {
    printf '%s\t%s\t%s\n' "$KIND" "$1" "$J_ENABLED" > "$DATA/tmp" && chmod 600 "$DATA/tmp" && mv "$DATA/tmp" "$JOURNAL" && sync
}
load_original() {
    valid_row "$ORIGINAL" || { log "FAILED invalid original $PKG"; return 1; }
    IFS="$TAB" read -r O_SERIAL O_INSTALLED O_HIDDEN O_ENABLED O_IDENTITY O_UID O_SYSTEM O_VERSION < "$ORIGINAL"
    [ "$SERIAL" = "$O_SERIAL" ] && [ "$IDENTITY" = "$O_IDENTITY" ] && [ "$HIDDEN" = "$O_HIDDEN" ] && [ "$UID_VALUE" = "$O_UID" ] && [ "$SYSTEM" = "$O_SYSTEM" ] && [ "$VERSION" = "$O_VERSION" ] && [ "$O_INSTALLED:$O_HIDDEN" = 1:0 ] || { log "CONFLICT identity/serial/hidden changed user=$USER_ID package=$PKG; no write"; return 1; }
}
save_original() {
    # Never overwrite a prior snapshot, even after restoration or failures.
    if [ -e "$ORIGINAL" ]; then load_original; return $?; fi
    cp "$DATA/query" "$DATA/tmp" && chmod 600 "$DATA/tmp" && mv "$DATA/tmp" "$ORIGINAL" && sync || return 1
    load_original
}
load_journal() {
    [ -f "$JOURNAL" ] || return 1
    awk -F '\t' 'NF!=3 {exit 1} END {if(NR!=1) exit 1}' "$JOURNAL" || { log "FAILED malformed journal $PKG"; return 1; }
    IFS="$TAB" read -r KIND PHASE J_ENABLED < "$JOURNAL"
    case "$J_ENABLED" in 0|1|2|3|4) ;; *) log "FAILED invalid journal state $PKG"; return 1 ;; esac
    case "$KIND:$PHASE" in disable:pending|disable:active|disable:restoring|disable:restored|uninstall:pending|uninstall:active|uninstall:restoring|uninstall:installed|uninstall:restored) return 0 ;; *) log "FAILED invalid journal $PKG"; return 1 ;; esac
}
set_enabled() {
    WANTED=$1
    if ! sh "$BACKEND" set "$PKG" "$USER_ID" "$WANTED" "$SERIAL" "$IDENTITY" "$ENABLED" > /dev/null 2>> "$DATA/events.log" </dev/null; then log "FAILED setter user=$USER_ID package=$PKG; journal retained"; return 1; fi
    query || return 1
    [ "$ENABLED" = "$WANTED" ] && [ "$INSTALLED" = 1 ] && load_original || { log "FAILED setter readback $PKG"; return 1; }
}
install_change() {
    CHANGE=$1
    if ! sh "$BACKEND" expect "$PKG" "$USER_ID" "$SERIAL" "$IDENTITY" "$ENABLED" "$INSTALLED" "$HIDDEN" > /dev/null 2>> "$DATA/events.log" </dev/null; then log "FAILED precondition $PKG"; return 1; fi
    # The adapter invokes only fixed local cmd subcommands; no eval and no deletion without -k.
    CMD_RC=0
    sh "$MODDIR/package-command.sh" "$CHANGE" "$PKG" "$USER_ID" "$VERSION" >> "$DATA/events.log" 2>&1 </dev/null || CMD_RC=$?
    query && load_original || return 1
    case "$CHANGE:$INSTALLED" in
        uninstall:0)
            J_ENABLED=$ENABLED
            # Even a non-zero command can have changed the installed flag. Keep evidence for retry/restore.
            atomic_journal pending || return 1
            ;;
        install:1)
            J_ENABLED=$ENABLED
            atomic_journal installed || return 1
            ;;
        *) log "FAILED $CHANGE readback $PKG"; return 1 ;;
    esac
    [ "$CMD_RC" = 0 ] || { log "FAILED $CHANGE return code=$CMD_RC after readback $PKG; journal retained"; return 1; }
    return 0
}
for PKG in $SELECTED; do
    allowed "$PKG" || { log "PROTECTED invalid manifest entry $PKG"; ERRORS=1; continue; }
    ORIGINAL="$DATA/$USER_ID.$PKG.original"
    JOURNAL="$DATA/$USER_ID.$PKG.journal"
    if [ -L "$ORIGINAL" ] || [ -L "$JOURNAL" ]; then log "FAILED symlink transaction file $PKG"; ERRORS=1; continue; fi
    query || { ERRORS=1; continue; }
    if [ "$OP" = status ]; then
        log "STATUS user=$USER_ID serial=$SERIAL package=$PKG installed=$INSTALLED hidden=$HIDDEN rawEnabled=$ENABLED uid=$UID_VALUE system=$SYSTEM version=$VERSION"
        if [ -f "$JOURNAL" ]; then log "JOURNAL $PKG $(cat "$JOURNAL")"; fi
        continue
    fi
    [ "$HIDDEN" = 0 ] || { log "SKIP hidden $PKG"; ERRORS=1; continue; }
    case "$OP" in
        apply|uninstall-user)
            if [ "$OP" = uninstall-user ]; then
                [ "$SYSTEM" = 1 ] || { log "PROTECTED non-system APK cannot be install-existing restored: $PKG"; ERRORS=1; continue; }
                [ "$ALLOW" = 1 ] || { log "PROTECTED system/shared-UID uninstall requires --allow-system-uninstall: $PKG"; ERRORS=1; continue; }
            fi
            if [ "$INSTALLED" = 0 ] && [ "$OP" = uninstall-user ] && [ -f "$JOURNAL" ]; then
                if load_journal && load_original && [ "$KIND" = uninstall ] && [ "$ENABLED" = "$J_ENABLED" ] && { [ "$PHASE" = active ] || [ "$PHASE" = pending ]; }; then
                    atomic_journal active || ERRORS=1; log "UNCHANGED already uninstalled-user $PKG"; continue
                fi
                log "CONFLICT uninstalled package state $PKG"; ERRORS=1; continue
            fi
            [ "$INSTALLED" = 1 ] || { log "SKIP not-installed $PKG"; ERRORS=1; continue; }
            if [ -f "$JOURNAL" ]; then
                if ! load_journal || ! load_original; then ERRORS=1; continue; fi
                EXPECT_KIND=disable; [ "$OP" != uninstall-user ] || EXPECT_KIND=uninstall
                [ "$KIND" = "$EXPECT_KIND" ] || [ "$PHASE" = restored ] || { log "CONFLICT prior transaction kind $PKG; restore it first"; ERRORS=1; continue; }
                if [ "$PHASE" = active ] || [ "$PHASE" = pending ]; then
                    if [ "$OP" = apply ] && [ "$ENABLED" = 3 ]; then atomic_journal active || ERRORS=1; log "UNCHANGED already applied $PKG"; continue; fi
                    [ "$ENABLED" = "$O_ENABLED" ] || { log "CONFLICT external enabled-state change $PKG"; ERRORS=1; continue; }
                elif [ "$PHASE" = restoring ]; then
                    log "CONFLICT interrupted restoration $PKG; retry restore first"; ERRORS=1; continue
                else
                    [ "$ENABLED" = "$O_ENABLED" ] || { log "CONFLICT changed since restoration $PKG"; ERRORS=1; continue; }
                fi
            else
                # Pre-existing disabled states belong to the user, not this module.
                if [ "$OP" = apply ] && [ "$ENABLED" -ge 2 ]; then log "SKIP originally disabled raw=$ENABLED $PKG"; continue; fi
                save_original || { ERRORS=1; continue; }
                [ "$ENABLED" = "$O_ENABLED" ] && [ "$INSTALLED" = "$O_INSTALLED" ] || { log "CONFLICT orphan snapshot state changed $PKG"; ERRORS=1; continue; }
            fi
            if [ "$OP" = apply ]; then
                if [ "$O_ENABLED" -ge 2 ]; then log "SKIP originally disabled raw=$O_ENABLED $PKG"; continue; fi
                KIND=disable J_ENABLED=3
                if [ $((UID_VALUE % 100000)) -lt 10000 ]; then log "WARN system/shared-UID appId=$((UID_VALUE % 100000)): DONT_KILL_APP only; existing process may continue $PKG"; fi
                atomic_journal pending && set_enabled 3 && atomic_journal active || { ERRORS=1; continue; }
                log "APPLIED disable-user DONT_KILL_APP user=$USER_ID package=$PKG"
            else
                KIND=uninstall J_ENABLED=$ENABLED
                atomic_journal pending && install_change uninstall && atomic_journal active || { ERRORS=1; continue; }
                log "UNINSTALLED-USER keep-data user=$USER_ID package=$PKG; data restoration NOT guaranteed"
            fi
            ;;
        restore|restore-install)
            if [ ! -f "$JOURNAL" ]; then log "SKIP no module change $PKG"; continue; fi
            load_journal && load_original || { ERRORS=1; continue; }
            EXPECT_KIND=disable; [ "$OP" != restore-install ] || EXPECT_KIND=uninstall
            [ "$KIND" = "$EXPECT_KIND" ] || { log "SKIP use the matching restore command $PKG"; ERRORS=1; continue; }
            if [ "$PHASE" = restored ]; then log "UNCHANGED already restored $PKG"; continue; fi
            if [ "$KIND" = disable ]; then
                [ "$INSTALLED" = "$O_INSTALLED" ] || { log "CONFLICT installed state changed $PKG"; ERRORS=1; continue; }
                if [ "$ENABLED" = "$O_ENABLED" ]; then atomic_journal restored || ERRORS=1; log "RESTORED already original $PKG"; continue; fi
                [ "$ENABLED" = 3 ] || { log "CONFLICT external enabled-state change $PKG; no write"; ERRORS=1; continue; }
                atomic_journal restoring && set_enabled "$O_ENABLED" && atomic_journal restored || { ERRORS=1; continue; }
                log "RESTORED rawEnabled=$O_ENABLED user=$USER_ID package=$PKG"
            else
                if [ "$INSTALLED" = 0 ]; then
                    [ "$ENABLED" = "$J_ENABLED" ] && [ "$O_INSTALLED" = 1 ] || { log "CONFLICT uninstall post-state $PKG"; ERRORS=1; continue; }
                    atomic_journal restoring && install_change install || { ERRORS=1; continue; }
                else
                    if [ "$ENABLED" = "$O_ENABLED" ]; then
                        atomic_journal restored || ERRORS=1; log "RESTORED installed/state already original $PKG"; continue
                    fi
                    [ "$PHASE" = installed ] || [ "$PHASE" = restoring ] || { log "CONFLICT external reinstall $PKG"; ERRORS=1; continue; }
                    [ "$ENABLED" = "$J_ENABLED" ] || { log "CONFLICT reinstall post-state $PKG"; ERRORS=1; continue; }
                fi
                # install-existing may reset raw enabled state. Restore it only after our verified installation.
                if [ "$ENABLED" != "$O_ENABLED" ]; then
                    atomic_journal installed && set_enabled "$O_ENABLED" || { ERRORS=1; continue; }
                fi
                atomic_journal restored || { ERRORS=1; continue; }
                log "RESTORED installed/raw-enabled only user=$USER_ID package=$PKG; data restoration NOT guaranteed"
            fi
            ;;
    esac
done
exit "$ERRORS"
