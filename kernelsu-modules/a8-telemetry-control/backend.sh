#!/system/bin/sh
# No configurable executable, network access, or killing fallback.
HERE=$(cd "$(dirname "$0")" && pwd)
CLASSPATH="$HERE/helper.dex" /system/bin/app_process /system/bin TelemetryControl "$@" </dev/null
