#!/bin/bash
# Rex benchmark and no-JavaScript suite on one device, with no UI at all.
#
#   ./run-on-device.sh <adb-serial>
#
# Expects rex-device.apk and rex-device-test.apk beside it, copied from a `-PrexBench` build:
#   ./gradlew -PrexBench :rex-device:assembleRelease :rex-device:assembleReleaseAndroidTest
# Installs rex-device.apk (package rex.device.test) and its instrumentation APK on that serial only,
# runs the benchmark and the suites that launch no Activity and show nothing (the Activity test and
# the clipboard test, whose write Android shows as an overlay, are excluded), prints the RexBench
# lines and the pass/fail summary, then uninstalls both packages. It changes no device setting and
# touches no other package. The full output is kept in run-<serial>-<time>.txt next to this script.
set -u
SERIAL="${1:?usage: run-on-device.sh <adb-serial>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP=rex.device.test
TEST=rex.device.test.test
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$HERE/run-$(echo "$SERIAL" | tr ':/' '__')-$STAMP.txt"
adb_() { adb -s "$SERIAL" "$@"; }

for pkg in "$APP" "$TEST"; do
  if adb_ shell pm path "$pkg" 2>/dev/null | grep -q package:; then
    echo "$pkg is already installed on $SERIAL; refusing to replace or remove it." >&2
    exit 2
  fi
done

cleanup() {
  adb_ uninstall "$TEST" >/dev/null 2>&1
  adb_ uninstall "$APP" >/dev/null 2>&1
}
trap cleanup EXIT

{
  echo "serial=$SERIAL started=$STAMP"
  echo "device=$(adb_ shell getprop ro.product.manufacturer | tr -d '\r') $(adb_ shell getprop ro.product.model | tr -d '\r') sdk=$(adb_ shell getprop ro.build.version.sdk | tr -d '\r')"
} | tee "$OUT"

adb_ install -t "$HERE/rex-device.apk" >>"$OUT" 2>&1 || { echo "install of rex-device.apk failed (see $OUT)"; exit 1; }
adb_ install -t "$HERE/rex-device-test.apk" >>"$OUT" 2>&1 || { echo "install of rex-device-test.apk failed (see $OUT)"; exit 1; }

# Logcat lines from this run only: the device clock before the run starts.
SINCE=$(adb_ shell "date '+%m-%d %H:%M:%S.000'" | tr -d "\r")
CLASSES=${REX_CLASSES:-rex.device.ArtBenchmarkTest,rex.test.NoJavaScriptTest,rex.test.ClosureTest,rex.test.ValuesTest,rex.test.DriftTest}
SKIP=${REX_SKIP-'rex.test.NoJavaScriptTest#a module in another Gradle project is found with no list edited'}
# The benchmark prints its lines to stdout too, which am instrument -r carries in its stream.
adb_ shell "am instrument -w -r -e class $CLASSES -e notClass '$SKIP' $TEST/androidx.test.runner.AndroidJUnitRunner" >"$OUT.raw" 2>&1
STATUS=$?
cat "$OUT.raw" >>"$OUT"
# Pull the RexBench lines from the instrumentation process's log as well, in case stdout was cut.
adb_ logcat -d -v brief -T "$SINCE" -s RexBench:I >"$OUT.log" 2>&1
echo "--- logcat RexBench ---" >>"$OUT"; cat "$OUT.log" >>"$OUT"

echo
echo "=== RexBench ==="
grep -h "RexBench" "$OUT.log" | sed 's/^I\/RexBench([ 0-9]*): //' | awk '!seen[$0]++'
echo
echo "=== Tests ==="
grep -E "^INSTRUMENTATION_STATUS: (class|test)=" "$OUT.raw" | paste - - | sed 's/INSTRUMENTATION_STATUS: //g' | awk '!seen[$0]++' >"$OUT.names"
FAILS=$(grep -c "^INSTRUMENTATION_STATUS_CODE: -2" "$OUT.raw")
grep -E "^(OK \(|FAILURES!!!|Tests run:|INSTRUMENTATION_FAILED|INSTRUMENTATION_RESULT: shortMsg)" "$OUT.raw"
[ "$FAILS" -gt 0 ] && { echo "failed tests:"; grep -B1 -A3 "INSTRUMENTATION_STATUS_CODE: -2" "$OUT.raw" | grep -E "test=|stack=" | head -20; }
rm -f "$OUT.raw" "$OUT.log" "$OUT.names"
echo "full output: $OUT"
grep -q "^OK (" "$OUT" && exit 0 || exit 1
