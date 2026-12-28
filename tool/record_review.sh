#!/bin/bash
# record_review.sh APP_DIR BUNDLE UDID OUT
# Films the booted simulator while integration_test/review_walkthrough_test.dart
# runs, for Apple App Review. The recording starts the moment the app's own
# process appears, so it opens on the app launching, and stops when the
# walkthrough ends. Writes OUT/walkthrough.mp4 and OUT/summary.txt.
#
# Like tool/ios_gate.sh: a test that is built and installed but never starts
# (the app sits on its launch screen because the test runner never attached)
# is stopped after 5 minutes and run once more, with a fresh recording; and
# the whole test has a 15-minute limit.
set -u
app_dir=$1 bundle=$2 udid=$3 out=$4
mkdir -p "$out"
out=$(cd "$out" && pwd)
limit() { local secs=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$secs" "$@"; }
started() { grep -E '^[0-9]{2}:[0-9]{2} \+[0-9]+( -[0-9]+)?: ' "$1" 2>/dev/null | grep -qv ': loading '; }
stop_recording() {
  pkill -INT -f "recordVideo --codec=h264 --force $out/walkthrough.mp4" 2>/dev/null || true
  for _ in $(seq 1 20); do pgrep -f "recordVideo --codec=h264 --force $out/walkthrough.mp4" >/dev/null || break; sleep 1; done
  kill "$watcher" 2>/dev/null || true
}
rc=1
for attempt in 1 2; do
  xcrun simctl uninstall "$udid" "$bundle" >/dev/null 2>&1 || true
  rm -f "$out/walkthrough.mp4"
  (
    for _ in $(seq 1 6000); do
      if xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -q "$bundle"; then
        exec xcrun simctl io "$udid" recordVideo --codec=h264 --force "$out/walkthrough.mp4"
      fi
      sleep 0.1
    done
  ) > "$out/recorder-$attempt.log" 2>&1 &
  watcher=$!
  (cd "$app_dir" && limit 900 flutter test integration_test/review_walkthrough_test.dart -d "$udid" \
    --reporter expanded --dart-define=ARTIFACT_DIR="$out/result") > "$out/walkthrough.log" 2>&1 &
  tp=$!
  built=0; stuck=0
  while kill -0 "$tp" 2>/dev/null; do
    sleep 10
    if [ $built -eq 0 ] && grep -q 'Xcode build done' "$out/walkthrough.log"; then built=$(date +%s); fi
    if [ $built -gt 0 ] && ! started "$out/walkthrough.log" && [ $(( $(date +%s) - built )) -gt 300 ]; then
      stuck=1; pkill -TERM -P "$tp" 2>/dev/null; kill "$tp" 2>/dev/null; break
    fi
  done
  wait "$tp"; rc=$?
  [ $stuck -eq 1 ] && rc=143
  sleep 2
  stop_recording
  [ $rc -eq 0 ] && break
  started "$out/walkthrough.log" && break
  cp "$out/walkthrough.log" "$out/walkthrough-attempt$attempt.log"
  echo "RETRY: the walkthrough never started on the simulator" | tee -a "$out/summary.txt"
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
done
size=$(stat -f%z "$out/walkthrough.mp4" 2>/dev/null || echo 0)
secs=$(mdls -raw -name kMDItemDurationSeconds "$out/walkthrough.mp4" 2>/dev/null || echo '?')
{
  echo "walkthrough test exit code: $rc"
  echo "video: walkthrough.mp4, $size bytes, ${secs}s"
  grep -E "All tests passed|Some tests failed" "$out/walkthrough.log" | tail -1
} | tee -a "$out/summary.txt"
[ $rc -eq 0 ] && [ "$size" -gt 100000 ]
