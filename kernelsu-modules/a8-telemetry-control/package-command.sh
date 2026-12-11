#!/system/bin/sh
# Invoked after controller snapshot + identity check. Always per-user and keep-data.
set -u
[ "$(id -u)" = 0 ] && [ "$#" = 4 ] || exit 1
case "$3" in ''|*[!0-9]*) exit 1 ;; esac
case "$4" in ''|*[!0-9]*) exit 1 ;; esac
case "$2" in
    com.mobiletools.systemhelper|com.oppo.ctautoregist|com.coloros.regservice|com.oplus.olc|com.xiaomi.registration|com.miui.dmregservice|com.xiaomi.security.onetrack|com.miui.misightservice|com.miui.analytics|com.vivo.devicereg|com.huawei.android.UEInfoCheck|com.huawei.android.AutoRegSms|com.huawei.regservice|com.hihonor.android.UEInfoCheck|com.hihonor.android.AutoRegSms|com.hihonor.regservice|com.meizu.regservice|cn.nubia.register) ;;
    *) exit 1 ;;
esac
case "$1" in
    uninstall) exec /system/bin/cmd package uninstall -k --user "$3" --versionCode "$4" "$2" </dev/null ;;
    install) exec /system/bin/cmd package install-existing --user "$3" "$2" </dev/null ;;
    *) exit 1 ;;
esac
