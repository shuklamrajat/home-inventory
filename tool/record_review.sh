#!/bin/bash
# record_review.sh APP_DIR BUNDLE UDID OUT
# Films the booted simulator while integration_test/review_walkthrough_test.dart
# runs, for Apple App Review. The recording starts the moment the app's own
# process appears, so it opens on the app launching, and stops when the
# walkthrough ends. Writes OUT/walkthrough.mp4 and OUT/summary.txt.
set -u
app_dir=$1 bundle=$2 udid=$3 out=$4
mkdir -p "$out"
rec_pid=""
(
  for _ in $(seq 1 3000); do
    if xcrun simctl spawn "$udid" launchctl list 2>/dev/null | grep -q "$bundle"; then
      exec xcrun simctl io "$udid" recordVideo --codec=h264 --force "$out/walkthrough.mp4"
    fi
    sleep 0.1
  done
) > "$out/recorder.log" 2>&1 &
watcher=$!
(cd "$app_dir" && flutter test integration_test/review_walkthrough_test.dart -d "$udid" \
  --dart-define=ARTIFACT_DIR=/tmp/walkthrough) > "$out/walkthrough.log" 2>&1
rc=$?
sleep 2
# simctl finishes the file cleanly on SIGINT.
pkill -INT -f "recordVideo --codec=h264 --force $out/walkthrough.mp4" 2>/dev/null || true
for _ in $(seq 1 30); do kill -0 $watcher 2>/dev/null || break; sleep 1; done
kill $watcher 2>/dev/null || true
size=$(stat -f%z "$out/walkthrough.mp4" 2>/dev/null || echo 0)
secs=$(python3 - "$out/walkthrough.mp4" <<'PY' 2>/dev/null || echo 0
import subprocess, sys
r = subprocess.run(['mdls', '-raw', '-name', 'kMDItemDurationSeconds', sys.argv[1]], capture_output=True, text=True)
print(r.stdout.strip())
PY
)
{
  echo "walkthrough test exit code: $rc"
  echo "video: walkthrough.mp4, $size bytes, ${secs}s"
  grep -E "All tests passed|Some tests failed" "$out/walkthrough.log" | tail -1
} | tee "$out/summary.txt"
[ $rc -eq 0 ] && [ "$size" -gt 100000 ]
