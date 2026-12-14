#!/system/bin/sh
# KernelSU manager installation: module-local immutable assets only.
SKIPMOUNT=true
ui_print '- Telemetry Control: installation does not change package state.'
ui_print '- Action applies/restores HONOR user0. Boot apply defaults OFF.'
ui_print '- Existing external snapshots and boot choice are preserved on upgrades.'
set_perm_recursive "$MODPATH" 0 0 0755 0644
for name in ctl.sh backend.sh package-command.sh service.sh action.sh uninstall.sh; do
    set_perm "$MODPATH/$name" 0 0 0755
 done
