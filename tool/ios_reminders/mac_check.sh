#!/usr/bin/env bash
# The whole iPhone and iPad check for one app on a Mac at a desk: phone
# reminders on a real iOS, then every end-to-end test on the iPhone, then on
# the iPad. It only tests: no code is changed, nothing is uploaded.
#
# Usage, from the repository's root, on a clean checkout:
#   tool/ios_reminders/mac_check.sh <app> <app dir> [reminders|iphone|ipad ...]
#   tool/ios_reminders/mac_check.sh stashbird apps/pump_log
#   tool/ios_reminders/mac_check.sh glowshelf apps/beauty_shelf
# With no parts named it does all three. Reminders take most of an hour,
# since they wait for real minutes and restart the simulator.
# To run again only what is left: TESTS="name name" before the command picks
# stories by file name, and ONLY=settings picks the reminders' last part.
#
# It uses the iPhone 17 and the 13-inch iPad Pro already on the Mac and never
# makes or deletes a simulator. This app is removed from them first, with
# whatever test data it held. Other apps on them are left alone. One check at
# a time: both apps use the same two simulators.
#
# Results: tool/test-output/mac-check/<app>/summary.txt, with pictures and
# logs beside it (not committed). Exit code 0 means everything passed.
set -uo pipefail
app=$1 dir=$2; shift 2
parts="${*:-reminders iphone ipad}"
[ -d "$dir/ios" ] || { echo "Run this from the repository's root: no $dir/ios here"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
out=tool/test-output/mac-check/$app; mkdir -p "$out"; sum=$out/summary.txt; : > "$sum"
say() { echo "$*" | tee -a "$sum"; }
command -v caffeinate >/dev/null && { caffeinate -i -w $$ & } # awake only while this runs; the lid must stay open

sim() { # sim <name starts with>: the newest one of that kind, "udid name"
  xcrun simctl list devices available -j | python3 -c "
import json, sys
best = None
for runtime, devices in json.load(sys.stdin)['devices'].items():
    if '.iOS-' not in runtime: continue
    version = [int(n) for n in runtime.split('.iOS-')[1].split('-')]
    for d in devices:
        if d['name'] == sys.argv[1] or (sys.argv[1] != 'iPhone 17' and d['name'].startswith(sys.argv[1])):
            if best is None or version > best[0]: best = (version, d['udid'], d['name'])
print(*best[1:] if best else '')" "$1"
}
say "$app at $(git rev-parse --short HEAD) on $(git branch --show-current), $(date '+%Y-%m-%d %H:%M %Z')"
say "$(flutter --version 2>/dev/null | head -1) (written and passed on 3.47.9), $(xcodebuild -version | head -1)"
[ -n "$(git status --porcelain)" ] && say "NOTE: this checkout has changes of its own"
[ "$(python3 -c "import time; print(time.timezone)")" = 18000 ] || say "NOTE: the tests were written for New York time; this Mac is on $(date +%Z)"

# Nothing is downloaded behind the owner's back: the packages are the ones the
# first version already used, so they should be on this Mac.
(cd "$dir" && flutter pub get --offline --enforce-lockfile) > "$out/build.log" 2>&1 || { tail -20 "$out/build.log"; say "STOPPED: packages are missing on this Mac. Ask its owner before running flutter pub get"; exit 3; }
(cd "$dir" && flutter build ios --simulator --debug) >> "$out/build.log" 2>&1 || { tail -40 "$out/build.log"; say "FAIL the app didn't build, see build.log"; exit 1; }
say "PASS builds for the simulator"
fails=0
for part in $parts; do
  case $part in reminders|iphone) want="iPhone 17" ;; ipad) want="iPad Pro 13-inch" ;; *) echo "no part called $part"; exit 2 ;; esac
  found=$(sim "$want"); udid=${found%% *} name=${found#* }
  [ -n "$udid" ] || { say "FAIL $part: no $want simulator on this Mac (none was made)"; fails=$((fails + 1)); continue; }
  say "--- $part on $name"
  if [ "$part" = reminders ]; then
    SIM=$udid "$here/run.sh" "$app" "$dir/build/ios/iphonesimulator/Runner.app" "$want" "$out/reminders" || fails=$((fails + 1))
    cat "$out/reminders/summary.txt" >> "$sum"
    # The story tests build over this file, so each part starts from the plain app.
  else
    xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null
    (cd "$dir" && flutter build ios --simulator --debug) >> "$out/build.log" 2>&1
    tool/ios_gate.sh "$dir" "com.studioswiddle.$app" "$udid" "$out/$part" "$name" || fails=$((fails + 1))
    cat "$out/$part/summary.txt" >> "$sum"
  fi
  xcrun simctl shutdown "$udid" >/dev/null 2>&1
done
say "$([ $fails = 0 ] && echo 'ALL PASSED' || echo "$fails of the parts failed")"
[ "$fails" = 0 ]
