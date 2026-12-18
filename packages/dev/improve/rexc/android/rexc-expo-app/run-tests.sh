#!/bin/bash
# Installs the spike app and its instrumentation APK on one emulator or device, runs
# RexcExpoAppTest (or the given -e class filter), prints the RexcBench lines and the result, then
# uninstalls both packages. Touches no other package and no setting.
#
#   run-tests.sh <adb-serial> <apk-root> <debug|release> [class-filter] [output-file]
#   apk-root: <app>/android/app/build/outputs/apk
set -u
SERIAL="${1:?serial}"; ROOT="${2:?apk root}"; VARIANT="${3:?debug|release}"
FILTER="${4:-dev.rexcspike.app.RexcExpoAppTest}"
OUT="${5:-$(pwd)/run-$VARIANT-$(date +%Y%m%d-%H%M%S).txt}"
APP=dev.rexcspike.app; TEST=dev.rexcspike.app.test
adb_() { adb -s "$SERIAL" "$@"; }
for pkg in "$APP" "$TEST"; do
  if adb_ shell pm path "$pkg" 2>/dev/null | grep -q package:; then
    echo "$pkg is already installed on $SERIAL; refusing to replace or remove it." >&2; exit 2
  fi
done
trap 'adb_ uninstall "$TEST" >/dev/null 2>&1; adb_ uninstall "$APP" >/dev/null 2>&1' EXIT
echo "serial=$SERIAL variant=$VARIANT filter=$FILTER" | tee "$OUT"
adb_ install -t "$ROOT/$VARIANT/app-$VARIANT.apk" >>"$OUT" 2>&1 || { echo "install failed"; tail -3 "$OUT"; exit 1; }
adb_ install -t "$ROOT/androidTest/$VARIANT/app-$VARIANT-androidTest.apk" >>"$OUT" 2>&1 || { echo "test install failed"; tail -3 "$OUT"; exit 1; }
SINCE=$(adb_ shell "date '+%m-%d %H:%M:%S.000'" | tr -d '\r')
adb_ shell "am instrument -w -r -e class $FILTER $TEST/androidx.test.runner.AndroidJUnitRunner" >"$OUT.raw" 2>&1
cat "$OUT.raw" >>"$OUT"
echo "--- logcat ---" >>"$OUT"
adb_ logcat -d -v brief -T "$SINCE" RexcBench:I ReactNativeJS:V ReactNative:W ExpoModulesCore:V Expo:V AndroidRuntime:E DEBUG:F libc:F TestRunner:W '*:S' >>"$OUT" 2>&1
echo "=== RexcBench ==="
grep -h "I/RexcBench" "$OUT" | sed 's/^I\/RexcBench([ 0-9]*): //'
echo "=== Result ==="
grep -E "^(OK \(|FAILURES!!!|Tests run:|INSTRUMENTATION_FAILED|INSTRUMENTATION_RESULT: shortMsg)" "$OUT.raw"
grep -A2 "INSTRUMENTATION_STATUS: stack=" "$OUT.raw" | head -60
rm -f "$OUT.raw"
echo "full output: $OUT"
grep -q "^OK (" "$OUT"
