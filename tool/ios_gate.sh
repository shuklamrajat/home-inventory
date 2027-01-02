#!/usr/bin/env bash
# The iPhone and iPad half of the release gate (the Android half is
# tool/device_part.sh). Runs on a GitHub macOS machine, on one booted
# simulator, for one app.
#
# What could go wrong on iOS, written down before the script:
#   1. The app doesn't build for iOS at all, or only in debug (the release,
#      ahead-of-time build is checked by the workflow before this runs).
#   2. The app carries the wrong bundle id (com.shuklamrajat) or name.
#   3. It dies on launch on iOS only: a plugin with no iOS side, a missing
#      Info.plist entry (camera, photos), the ads SDK without its app id.
#   4. It draws, then breaks on first real use: SQLite, file paths, the
#      share sheet, the file picker behave differently on iOS.
#   5. Layout breaks on a notched iPhone (safe areas) or on a big iPad.
#   6. The app built on its own (no test harness attached) dies at launch or
#      on its second launch.
# First the app is installed and launched on its own twice, like a person
# opening it, with a picture after each launch. Then every app test (integration_test/*_test.dart) runs on the simulator. While
# each runs, the screen is recorded to video and photographed every few
# seconds, so a person can watch what the test did. Crash reports written
# by iOS during a test fail that test even if the test itself passed.
#
# Exit codes, also written to $out/status: 0 all passed, 1 something failed.
# Usage: tool/ios_gate.sh <app dir> <bundle id> <simulator udid> <out dir> <label>
set -uo pipefail
# macOS has no GNU timeout: perl's alarm does the same job.
limit() { local secs=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$secs" "$@"; }
app=$1 bundle=$2 udid=$3 out=$4 label=$5
rm -rf "$out"
mkdir -p "$out"
out=$(cd "$out" && pwd)
echo "Device: $label ($(xcrun simctl list devices | grep "$udid" | sed 's/^ *//'))" > "$out/summary.txt"
reports="$HOME/Library/Logs/DiagnosticReports"
mkdir -p "$reports"

status=0
# Launch check: the plain app, opened twice, must still be running each time.
runner=$(find "$app/build/ios/iphonesimulator" -maxdepth 1 -name '*.app' | head -n 1)
if [ -n "$runner" ]; then
  mkdir -p "$out/shots/launch"
  xcrun simctl uninstall "$udid" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$runner"
  touch "$out/.before-launch"
  ok=1
  for n in 1 2; do
    xcrun simctl launch "$udid" "$bundle" > "$out/launch-$n.txt" 2>&1 || { ok=0; echo "launch $n: simctl launch failed: $(cat "$out/launch-$n.txt")" | tee -a "$out/summary.txt"; }
    sleep 12
    xcrun simctl io "$udid" screenshot "$out/shots/launch/launch-$n.png" >/dev/null 2>&1 || true
    # Read the whole list first: grep -q stops early, and with pipefail the
    # cut-off launchctl reads as a failure even when the app is running.
    running=$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null || true)
    echo "$running" | grep "$bundle" > "$out/launchctl-$n.txt" || { ok=0; echo "launch $n: $bundle not in launchctl list" | tee -a "$out/summary.txt"; }
    xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    sleep 2
  done
  crashed=$(find "$reports" -newer "$out/.before-launch" -name 'Runner*' 2>/dev/null | head -n 3)
  if [ $ok -eq 1 ] && [ -z "$crashed" ]; then
    echo "PASS launch twice on its own" | tee -a "$out/summary.txt"
  else
    echo "FAIL launch: the app was not running after launch, or iOS wrote a crash report" | tee -a "$out/summary.txt"
    [ -n "$crashed" ] && { mkdir -p "$out/crash"; cp $crashed "$out/crash/"; }
    status=1
  fi
  rm -f "$out/.before-launch"
else
  echo "FAIL launch: no simulator build found" | tee -a "$out/summary.txt"
  status=1
fi

# True once the log shows a test running (any line past "loading").
test_started() {
  grep -E '^[0-9]{2}:[0-9]{2} \+[0-9]+( -[0-9]+)?: ' "$1" 2>/dev/null | grep -qv ': loading '
}

for t in "$app"/integration_test/*_test.dart; do
  name=$(basename "$t" .dart)
  # TESTS="app_e2e_test ads_e2e_test" runs just those.
  case " ${TESTS:-$name} " in *" $name "*) ;; *) continue ;; esac
  art="$out/files/$name"
  mkdir -p "$art" "$out/shots/$name"
  xcrun simctl uninstall "$udid" "$bundle" >/dev/null 2>&1 || true
  touch "$out/.before-$name"
  # Video of the whole test, and a still every 6 seconds.
  xcrun simctl io "$udid" recordVideo --codec=h264 --force "$out/shots/$name/$name.mp4" >/dev/null 2>&1 &
  rec=$!
  (
    i=0
    while sleep 6; do
      i=$((i + 1))
      xcrun simctl io "$udid" screenshot "$out/shots/$name/$(printf '%03d' $i).png" >/dev/null 2>&1 || true
    done
  ) &
  shots=$!
  start=$(date +%s)
  # A test that is built and installed but never starts (the app sits on its
  # launch screen because the test runner never attached) is stopped after 5
  # minutes and run once more. A test that started is never retried.
  for attempt in 1 2; do
    (cd "$app" && limit 1200 flutter test "integration_test/$name.dart" -d "$udid" --reporter expanded \
      --dart-define=ARTIFACT_DIR="$art" \
      --dart-define=ADMOB_BANNER_ID=ca-app-pub-0000000000000000/0000000000) > "$out/$name.log" 2>&1 &
    tp=$!
    built=0; stuck=0
    while kill -0 "$tp" 2>/dev/null; do
      sleep 10
      if [ $built -eq 0 ] && grep -q 'Xcode build done' "$out/$name.log"; then built=$(date +%s); fi
      if [ $built -gt 0 ] && ! test_started "$out/$name.log" && [ $(( $(date +%s) - built )) -gt 300 ]; then
        stuck=1
        pkill -TERM -P "$tp" 2>/dev/null; kill "$tp" 2>/dev/null
        break
      fi
    done
    wait "$tp"; rc=$?
    [ $stuck -eq 1 ] && rc=143
    [ $rc -eq 0 ] && break
    test_started "$out/$name.log" && break
    [ $attempt -eq 1 ] || break
    cp "$out/$name.log" "$out/$name-attempt1.log"
    echo "RETRY $name: the test never started on the simulator (stuck on the launch screen)" | tee -a "$out/summary.txt"
    xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$udid" "$bundle" >/dev/null 2>&1 || true
  done
  secs=$(( $(date +%s) - start ))
  # One last picture of where the test ended, then stop the recorders.
  xcrun simctl io "$udid" screenshot "$out/shots/$name/zz-end.png" >/dev/null 2>&1 || true
  kill "$shots" 2>/dev/null; wait "$shots" 2>/dev/null
  kill -INT "$rec" 2>/dev/null; wait "$rec" 2>/dev/null
  crashed=$(find "$reports" -newer "$out/.before-$name" \( -name 'Runner*' -o -name "*${bundle##*.}*" \) 2>/dev/null | head -n 3)
  if [ -n "$crashed" ]; then
    mkdir -p "$out/crash"
    cp $crashed "$out/crash/" 2>/dev/null || true
  fi
  if [ $rc -eq 0 ] && [ -z "$crashed" ]; then
    echo "PASS $name (${secs}s)" | tee -a "$out/summary.txt"
  elif [ -n "$crashed" ]; then
    echo "FAIL $name: iOS wrote a crash report (${secs}s): $(basename -a $crashed | tr '\n' ' ')" | tee -a "$out/summary.txt"
    status=1
  else
    echo "FAIL $name (${secs}s$([ $rc -eq 142 ] && echo ', over its 20-minute limit')$([ $rc -eq 143 ] && echo ', never started on the simulator, twice')):" | tee -a "$out/summary.txt"
    grep -E '══╡|Expected:|Actual:|Which:|^\s*#[0-9] |The following|Error' "$out/$name.log" | head -n 25 | tee -a "$out/summary.txt"
    echo "---- last lines of $name.log ----"
    tail -n 40 "$out/$name.log"
    status=1
  fi
  # The test's own expected-vs-observed record, when it writes one.
  for r in $(find "$art" -name result.json 2>/dev/null); do
    python3 - "$r" "$name" >> "$out/summary.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
checks = d.get('checks', [])
ok = sum(1 for c in checks if c.get('pass', c.get('ok')))
print(f"  {sys.argv[2]} {sys.argv[1].split('/files/')[-1]}: {ok}/{len(checks)} checks passed")
PY
  done
  rm -f "$out/.before-$name"
done
echo "$status" > "$out/status"
exit $status
