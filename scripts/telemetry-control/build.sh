#!/usr/bin/env bash
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
SDK=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-"$HOME/Library/Android/sdk"}}
JAR=${ANDROID_JAR:-"$SDK/platforms/android-35/android.jar"}
D8=${D8:-"$SDK/build-tools/35.0.0/d8"}
[ -f "$JAR" ] && [ -x "$D8" ] || { echo 'Set ANDROID_SDK_ROOT (API 35/build-tools 35.0.0), or ANDROID_JAR and D8.' >&2; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
javac --release 8 -cp "$JAR" -d "$TMP/classes" "$HERE/TelemetryControl.java"
jar cf "$TMP/helper.jar" -C "$TMP/classes" .
"$D8" --min-api 28 --output "$TMP" "$TMP/helper.jar"
cp "$TMP/classes.dex" "$ROOT/kernelsu-modules/a8-telemetry-control/helper.dex"
echo 'Built helper.dex (DEX 039, min API 28); runtime Binder compatibility remains untested.'
