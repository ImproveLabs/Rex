#!/bin/bash
# ART run through app_process (no app install). Usage: ./run-device.sh [group ...]
# The device is $ANDROID_SERIAL (set by `vpx _android-emulator -- -- ...` for the shared emulator,
# or `ANDROID_SERIAL=quest-3:5555` for the headset). Files go to /data/local/tmp/rexc-floors and are
# deleted afterwards. Extra VM flags via VMOPTS (e.g. VMOPTS=-Dfloors.quick=1).
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_SERIAL:?set ANDROID_SERIAL}"
A=(adb -s "$ANDROID_SERIAL")
D=/data/local/tmp/rexc-floors
state() {
  "${A[@]}" shell "dumpsys power | grep mWakefulness= | head -1; echo cpufreq kHz: \$(cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null | tr '\n' ' ')" | sed 's/^/# /'
}
trap '"${A[@]}" shell rm -rf $D >/dev/null 2>&1 || true' EXIT
"${A[@]}" shell "rm -rf $D && mkdir -p $D"
"${A[@]}" push -q out/art/floors.zip out/art/libfloors.so $D/
echo "# device $ANDROID_SERIAL: $("${A[@]}" shell getprop ro.product.model) API $("${A[@]}" shell getprop ro.build.version.sdk) $("${A[@]}" shell getprop ro.build.type); mac uptime before: $(uptime)"
state
"${A[@]}" shell "cd $D && app_process -Djava.class.path=$D/floors.zip -Dfloors.lib=$D/libfloors.so ${VMOPTS:-} $D floors.MainKt $*"
state
echo "# mac uptime after: $(uptime)"
echo "# leftover files in $D: $("${A[@]}" shell ls -R $D | tr '\n' ' ')"
