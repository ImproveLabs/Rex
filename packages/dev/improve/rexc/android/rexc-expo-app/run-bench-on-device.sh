#!/bin/bash
# The Rexc spike app (Expo SDK 59, React Native 0.89, Hermes; release build, R8, not debuggable):
# Hermes -> Kotlin and Rust -> Kotlin on the same @RexcModule instance, and Kotlin -> Rust closures.
#
#   ./run-on-device.sh <adb-serial>
#
# Runs only RexcExpoAppTest#z_benchmark: Application.onCreate starts Rexc, the test creates a React
# host with no Activity and no surface (Hermes loads the embedded bundle; nothing is shown), runs
# 7 rounds per series and destroys the host. Installs on that serial only, prints the RexcBench lines
# and the result, then uninstalls both packages. Changes no setting, touches no other package.
set -u
SERIAL="${1:?usage: run-on-device.sh <adb-serial>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP=dev.rexcspike.app; TEST=dev.rexcspike.app.test
OUT="$HERE/run-$(echo "$SERIAL" | tr ':/' '__')-$(date +%Y%m%d-%H%M%S).txt"
adb_() { adb -s "$SERIAL" "$@"; }
for pkg in "$APP" "$TEST"; do
  if adb_ shell pm path "$pkg" 2>/dev/null | grep -q package:; then
    echo "$pkg is already installed on $SERIAL; refusing to replace or remove it." >&2; exit 2
  fi
done
trap 'adb_ uninstall "$TEST" >/dev/null 2>&1; adb_ uninstall "$APP" >/dev/null 2>&1' EXIT
echo "serial=$SERIAL device=$(adb_ shell getprop ro.product.model | tr -d '\r') sdk=$(adb_ shell getprop ro.build.version.sdk | tr -d '\r')" | tee "$OUT"
adb_ install -t "$HERE/rexc-expo-app.apk" >>"$OUT" 2>&1 || { echo "install failed (see $OUT)"; exit 1; }
adb_ install -t "$HERE/rexc-expo-app-test.apk" >>"$OUT" 2>&1 || { echo "test install failed (see $OUT)"; exit 1; }
SINCE=$(adb_ shell "date '+%m-%d %H:%M:%S.000'" | tr -d '\r')
adb_ shell "am instrument -w -r -e class dev.rexcspike.app.RexcExpoAppTest#z_benchmark $TEST/androidx.test.runner.AndroidJUnitRunner" >"$OUT.raw" 2>&1
cat "$OUT.raw" >>"$OUT"
adb_ logcat -d -v brief -T "$SINCE" -s RexcBench:I >"$OUT.log" 2>&1
echo "--- logcat RexcBench ---" >>"$OUT"; cat "$OUT.log" >>"$OUT"
echo; echo "=== RexcBench ==="
grep -h "RexcBench" "$OUT.log" | sed 's/^I\/RexcBench([ 0-9]*): //' | grep -v "^sink="
echo; echo "=== Result ==="
grep -E "^(OK \(|FAILURES!!!|Tests run:|INSTRUMENTATION_RESULT: shortMsg)" "$OUT.raw"
rm -f "$OUT.raw" "$OUT.log"
echo "full output: $OUT"
grep -q "^OK (" "$OUT"
