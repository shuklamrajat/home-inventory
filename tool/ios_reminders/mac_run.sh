#!/usr/bin/env bash
# What is left for the Mac, in one go: first every open test of the nine-fixes
# update, then a TestFlight build of each app whose tests passed.
#
# Usage, with fresh clones of the five repositories side by side in <folder>,
# each on update/nine-fixes:
#   KEY_PATH=/path/to/AuthKey_23CY62U443.p8 \
#     <folder>/shift-pay/tool/ios_reminders/mac_run.sh <folder> [tests|builds]
# With neither named it does both. Results: <folder>/mac-run/summary.txt.
#
# What could go wrong, written down first:
#   1. It tests or builds old code: each clone must be clean and at the newest
#      commit on GitHub, or nothing starts.
#   2. An app with a failed test still gets a build: it doesn't.
#   3. One failure stops the rest: the next app still gets its turn.
#   4. Run again, it uploads the same build twice: one that went up is skipped.
#   5. The disk fills up: each app's build files go once it is done.
# It never sends anything to App Review. It installs nothing.
set -uo pipefail
root=$(cd "$1" && pwd); parts=${2:-tests builds}
out=$root/mac-run; mkdir -p "$out"; sum=$out/summary.txt
say() { echo "$*" | tee -a "$sum"; }
say "--- $(date '+%Y-%m-%d %H:%M %Z'), $parts"

# app, repository, folder, build number
apps='stashbird stashbird apps/pump_log 200
glowshelf glowshelf apps/beauty_shelf 200
tipwell shift-pay apps/tip_tracker 1100
wagebird shift-pay apps/hours_tracker 1000
wrenchnote fuel-service-log apps/fuel_log 800
housetally home-inventory apps/home_inventory 600'

for repo in stashbird glowshelf shift-pay fuel-service-log home-inventory; do
  cd "$root/$repo" 2>/dev/null || { say "STOPPED: no clone of $repo in $root"; exit 2; }
  git fetch -q origin update/nine-fixes || { say "STOPPED: can't reach GitHub for $repo"; exit 2; }
  [ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ] || { say "STOPPED: $repo isn't at the newest commit of update/nine-fixes"; exit 2; }
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { say "STOPPED: $repo has changes of its own"; exit 2; }
done

turn=0
check() { # check <app> <dir> <part> <tests>; each keeps its own log and pictures
  turn=$((turn + 1)); local name="$1, $3: $4" keep="$out/$turn-$1-$3"
  rm -rf "$keep" "$keep.log"
  if TESTS=$4 tool/ios_reminders/mac_check.sh "$1" "$2" "$3" > "$keep.log" 2>&1; then say "PASS $name"; local ok=0; else
    say "FAIL $name"; grep -E '^(FAIL|STOPPED)' "$keep.log" | sort -u | sed 's/^/  /' | tee -a "$sum"; local ok=1; fi
  cp -R "tool/test-output/mac-check/$1/$3" "$keep" 2>/dev/null || true
  return $ok
}
tests() { # every open test of one app; the reasons are in mac-list.md
  local bad=0
  case $1 in
    stashbird) check "$1" "$2" iphone "ads_e2e_test" || bad=1 ;;
    glowshelf)
      check "$1" "$2" iphone "ads_e2e_test review_walkthrough_test" || bad=1
      check "$1" "$2" ipad "review_walkthrough_test" || bad=1 ;;
    tipwell)
      check "$1" "$2" iphone "app_e2e_test review_walkthrough_test screens_ios_test" || bad=1
      check "$1" "$2" ipad "review_walkthrough_test screens_ios_test" || bad=1 ;;
    wagebird)
      check "$1" "$2" iphone "backup_e2e_test ads_e2e_test" || bad=1
      check "$1" "$2" iphone "backup_e2e_test" || bad=1 ;;
  esac
  return $bad
}

fails=0
while read -r -u 3 app repo dir build; do
  cd "$root/$repo"; done_file=$out/$app.passed
  commit=$(git rev-parse HEAD)
  case " $parts " in *" tests "*)
    rm -f "$done_file"
    if tests "$app" "$dir"; then echo "$commit" > "$done_file"; else fails=$((fails + 1)); fi
    rm -rf "${dir:?}/build" ;;
  esac
done 3<<< "$apps"
case " $parts " in *" builds "*)
  while read -r -u 3 app repo dir build; do
    cd "$root/$repo"; commit=$(git rev-parse HEAD)
    if [ -f "$out/$app-$build.uploaded" ]; then say "already in TestFlight: $app build $build"; continue; fi
    if [ "$(cat "$out/$app.passed" 2>/dev/null)" != "$commit" ]; then say "NOT BUILT: $app, its tests haven't passed on this commit"; fails=$((fails + 1)); continue; fi
    if tool/ios_reminders/mac_testflight.sh "$app" "$dir" "$build" > "$out/$app-build.log" 2>&1; then
      echo "$commit" > "$out/$app-$build.uploaded"; say "UPLOADED $app build $build to TestFlight"
    else say "FAIL $app build $build: $(grep -E '^(STOPPED|FAIL)' "$out/$app-build.log" | tail -1)"; fails=$((fails + 1)); fi
    rm -rf "${dir:?}/build"
  done 3<<< "$apps" ;;
esac
say "$([ $fails = 0 ] && echo 'ALL DONE' || echo "$fails left to look at")"
[ "$fails" = 0 ]
