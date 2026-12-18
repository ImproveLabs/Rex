#!/bin/bash
# Rexc buffers: tests and benchmark on one device, with no UI at all.
#
#   ./run-on-device.sh <adb-serial>        (or with ANDROID_SERIAL set)
#
# Expects rexc-buffers.apk and rexc-buffers-test.apk beside it, from a release build of the Rexc branch
# spike/buffers-android with its own package name:
#   ./gradlew -PrexcBench -PrexcAppId=rexc.buffers.test :rexc-device:assembleRelease :rexc-device:assembleReleaseAndroidTest
# Installs the app (package rexc.buffers.test) and its instrumentation APK (rexc.buffers.test.test) on
# that serial only, refusing if either is already installed; runs the buffer suite (rexc.test.BufferTest:
# frame loops, call-scoped, lifetime, threads, drift) and the buffer benchmark
# (rexc.device.BufferArtBenchmarkTest), none of which launches an Activity or shows anything; prints the
# RexcBench lines and the pass/fail summary; then uninstalls both packages. It changes no device setting
# and touches no other package. The full output is kept in run-<serial>-<time>.txt next to this script.
set -u
SERIAL="${1:-${ANDROID_SERIAL:-}}"
[ -n "$SERIAL" ] || { echo "usage: run-on-device.sh <adb-serial>" >&2; exit 64; }
HERE="$(cd "$(dirname "$0")" && pwd)"
APP=rexc.buffers.test
TEST=rexc.buffers.test.test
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

adb_ install -t "$HERE/rexc-buffers.apk" >>"$OUT" 2>&1 || { echo "install of rexc-buffers.apk failed (see $OUT)"; exit 1; }
adb_ install -t "$HERE/rexc-buffers-test.apk" >>"$OUT" 2>&1 || { echo "install of rexc-buffers-test.apk failed (see $OUT)"; exit 1; }

SINCE=$(adb_ shell "date '+%m-%d %H:%M:%S.000'" | tr -d "\r")
CLASSES=${REXC_CLASSES:-rexc.test.BufferTest,rexc.device.BufferArtBenchmarkTest}
adb_ shell "am instrument -w -r -e class $CLASSES $TEST/androidx.test.runner.AndroidJUnitRunner" >"$OUT.raw" 2>&1
cat "$OUT.raw" >>"$OUT"
adb_ logcat -d -v brief -T "$SINCE" -s RexcBench:I System.out:I >"$OUT.log" 2>&1
echo "--- logcat RexcBench ---" >>"$OUT"; cat "$OUT.log" >>"$OUT"

echo
echo "=== RexcBench ==="
grep -h "RexcBench" "$OUT.log" | grep -v "System.out" | sed 's/^I\/RexcBench([ 0-9]*): //' | awk '!seen[$0]++'
echo
echo "=== REXC-BUFFERS (test output) ==="
grep -h "REXC-BUFFERS" "$OUT.raw" "$OUT.log" | sed "s/^.*REXC-BUFFERS/REXC-BUFFERS/" | awk '!seen[$0]++'
echo
echo "=== Tests ==="
FAILS=$(grep -c "^INSTRUMENTATION_STATUS_CODE: -2" "$OUT.raw")
grep -E "^(OK \(|FAILURES!!!|Tests run:|INSTRUMENTATION_FAILED|INSTRUMENTATION_RESULT: shortMsg)" "$OUT.raw"
[ "$FAILS" -gt 0 ] && { echo "failed tests:"; grep -B1 -A3 "INSTRUMENTATION_STATUS_CODE: -2" "$OUT.raw" | grep -E "test=|stack=" | head -20; }
rm -f "$OUT.raw" "$OUT.log"
echo "full output: $OUT"
grep -q "^OK (" "$OUT" && exit 0 || exit 1
