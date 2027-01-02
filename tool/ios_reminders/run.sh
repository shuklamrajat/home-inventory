#!/usr/bin/env bash
# Phone reminders on a real iOS, for one app, on one simulator.
#
# The Linux tests (integration_test/reminders_e2e_test.dart) prove what each
# app decides to say and when. This proves the half they stand in for:
#   1. iOS asks only after "Turn on reminders", never at launch.
#   2. With the app killed, iOS shows the reminder at its minute, in words
#      that give nothing away on a lock screen.
#   3. A tap on it opens the right place from a cold start.
#   4. The phone restarted, the app never opened since: it still shows.
#   5. Opening the app again and again never doubles a reminder.
#   6. An edit moves it, and what it was about being gone removes it.
#   7. "Don't Allow": the app says so, opens iPhone Settings, and picks up
#      by itself once it is switched on there.
#   8. Another time zone: a clock-time reminder keeps its clock time.
#
# Usage: tool/ios_reminders/run.sh <app> <Runner.app> <simulator name> <out dir>
# It makes a simulator of its own and deletes it after. SIM=<udid> uses one
# that is already there instead, and only removes this app from it first.
# Evidence in <out dir>: pictures, what iOS stored (pending-*.txt), status.
set -uo pipefail
app=$1 runner=$2 device=$3 out=$4
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$out"; mkdir -p "$out"; out=$(cd "$out" && pwd)
say() { echo "$*" | tee -a "$out/summary.txt"; }
fails=0
check() { # check <what> <want> <got>
  if [ "$2" = "$3" ]; then say "PASS $1 ($3)"; else say "FAIL $1: want $2, got $3"; fails=$((fails + 1)); fi
}
bundle=com.studioswiddle.$app

runtime=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['runtimes'] if x.get('isAvailable') and x['name'].startswith('iOS')]; print(max(r,key=lambda x:[int(n) for n in x['version'].split('.')])['identifier'])")
if [ -n "${SIM:-}" ]; then udid=$SIM
else
  udid=$(xcrun simctl create "reminders-$app" "$device" "$runtime") || exit 1
  trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1; xcrun simctl delete "$udid" >/dev/null 2>&1' EXIT
fi
data="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data"
boot() { xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null; }
boot
say "$app on $device, $runtime, $(date '+%Y-%m-%d %H:%M %Z')"

xcodebuild build-for-testing -project "$here/ReminderProof.xcodeproj" -scheme ReminderProof \
  -destination "id=$udid" -derivedDataPath "$out/.dd" CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1 || { tail -40 "$out/build.log"; say "FAIL the test project didn't build"; exit 1; }
xctestrun=$(find "$out/.dd/Build/Products" -name '*.xctestrun' | head -1)

sit() { # sit <label> <test> [VAR=value...]: one sitting with the phone
  local label=$1 test=$2; shift 2
  local title; title="$(tr '[:lower:]' '[:upper:]' <<< "${app:0:1}")${app:1}"
  local vars=("TEST_RUNNER_BUNDLE=$bundle" "TEST_RUNNER_OUT=$out" "TEST_RUNNER_APP_TITLE=$title")
  for v in "$@"; do vars+=("TEST_RUNNER_$v"); done
  if env "${vars[@]}" xcodebuild test-without-building -xctestrun "$xctestrun" -destination "id=$udid" \
      -only-testing:"ReminderProof/ReminderProof/$test" > "$out/$label.log" 2>&1; then say "PASS $label"
  else
    fails=$((fails + 1)); say "FAIL $label: $(grep -E 'error:' "$out/$label.log" | sed 's/.*error: //' | head -2 | tr '\n' ' ')"
    [ -f "$out/screen.txt" ] && { echo "  on screen then:"; grep -oE "(label|value|identifier): '[^']*'" "$out/screen.txt" | awk '!seen[$0]++' | head -60 | sed 's/^/    /'; }
    [ -f "$out/screen.txt" ] && mv "$out/screen.txt" "$out/$label-failed.txt"
    [ -f "$out/screen.png" ] && mv "$out/screen.png" "$out/$label-failed.png"
  fi
}

fresh() {
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1
  xcrun simctl uninstall "$udid" "$bundle" >/dev/null 2>&1
  xcrun simctl install "$udid" "$runner"
  pref core.onboardingDone -bool true
  pref core.tourDone -bool true
  # Opened once so it makes its database; a busy Mac can take a while.
  xcrun simctl launch "$udid" "$bundle" >/dev/null
  local db i
  for i in $(seq 1 90); do
    sleep 2; db=$(database)
    [ -n "$db" ] && [ "$(sqlite3 -readonly "$db" "select count(*) from sqlite_master where type='table'" 2>/dev/null || echo 0)" -gt 1 ] && break
  done
  say "its database was ready after $((i * 2)) seconds"; sleep 4
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1; sleep 1
}
# Into the app's own settings file, through the simulator's settings server.
pref() {
  local k=$1 f; shift; f="$(xcrun simctl get_app_container "$udid" "$bundle" data)/Library/Preferences/$bundle"
  xcrun simctl spawn "$udid" defaults write "$f" "flutter.$k" "$@"
  xcrun simctl spawn "$udid" defaults read "$f" "flutter.$k" >> "$out/prefs.txt" 2>&1
}
database() { find "$(xcrun simctl get_app_container "$udid" "$bundle" data)" -name '*.sqlite' | head -1; }
sql() { # into the app's own database, app closed
  local db; db=$(database)
  sqlite3 "$db" "$1" || { say "seed failed: $1"; fails=$((fails + 1)); }
}

# What iOS itself holds for this app, one reminder a line.
held() {
  find "$data/Library/UserNotifications" -name '*.plist' 2>/dev/null | while read -r f; do echo "# ${f#"$data"/}"; plutil -convert xml1 -o - "$f" 2>/dev/null; done > "$out/pending-$1.xml"
  python3 "$here/pending.py" "$out/pending-$1.xml" "$bundle" > "$out/pending-$1.txt" 2>&1
  cat "$out/pending-$1.txt"
}
now=0
soon() { now=$(date +%s); at=$(( (now / 60 + ${1:-3}) * 60 )); } # a whole minute, a few minutes from now

settings=Settings never='' clock_hour=''
# Apps that speak at one hour of the day: the next time it is that hour.
on_the_hour() { now=$(date +%s); at=$(date -v"$clock_hour"H -v0M -v0S +%s); [ "$at" -gt $((now + 60)) ] || at=$(date -v+1d -v"$clock_hour"H -v0M -v0S +%s); }
midnight() { date -r "$at" -v0H -v0M -v0S "$@" +%s; }
case $app in
  tipwell)
    title='How was your shift?' opens='Save shift'
    seed() { sql "insert into jobs(id,name,rate_cents,created_at) values(1,'Harbor Grill',500,$now); $(for d in 3 4 5; do echo "insert into shifts(job_id,day,start_minute,end_minute,minutes,cash_cents,rate_cents,created_at,updated_at) values(1,'$(date -v-${d}d +%Y-%m-%d)',1020,1380,360,12000,500,$now,$now);"; done)"; pref tips.ask_days -array 1 2 3 4 5 6 7; }
    due() { pref tips.ask_minute -int $(( $(date -r "$at" +%-H) * 60 + $(date -r "$at" +%-M) )); }
    gone() { local day; day=$(date -r "$at" +%Y-%m-%d); [ "$(date -r "$at" +%H)" -lt 12 ] && day=$(date -r "$at" -v-1d +%Y-%m-%d); sql "insert into shifts(id,job_id,day,minutes,rate_cents,created_at,updated_at) values(99,1,'$day',360,500,$now,$now);"; } ;;
  wagebird)
    title='Still on the clock?' opens='Clock out'
    seed() { sql "insert into jobs(id,name,rate_cents,created_at) values(1,'Cafe',2000,$now);"; }
    due() { sql "delete from shifts; insert into shifts(id,job_id,start,rate_cents,updated_at) values(1,1,$((at - 36000)),2000,$now);"; }
    gone() { sql "update shifts set \"end\"=$now;"; } ;;
  stashbird)
    title='It’s time' opens='Start' never='pump|milk|breast|baby|session|stash'
    seed() { pref pump.day_interval_min -int 180; pref pump.night_interval_min -int 180; pref pump.remind_at_night -bool true; } # so it can run at any hour
    due() { local e=$(( at - 10800 )); sql "delete from sessions; insert into sessions(id,start_ms,end_ms,day,left_tenths,right_tenths,created_ms,updated_ms) values(1,$((e - 1200))000,${e}000,'$(date -r "$e" +%Y-%m-%d)',900,850,${e}000,${e}000);"; }
    gone() { sql "delete from sessions;"; } ;;
  glowshelf)
    title='Evening routine' opens='Cleanser'
    # An evening routine set between midnight and 5 AM belongs to the day
    # before; a check running that late uses one without a part of the day.
    part=evening; h=$(date +%-H); { [ "$h" -ge 22 ] || [ "$h" -lt 5 ]; } && part=any
    seed() { sql "insert into products(id,name,area,category,status,created_at,updated_at) values(1,'Cleanser','skincare','cleanser','inUse',${now}000,${now}000); insert into routines(id,name,time_of_day,created_at) values(1,'Evening','$part',${now}000); insert into routine_steps(routine_id,product_id) values(1,1);"; }
    due() { sql "delete from usage_log; update routines set reminder_minute=$(( $(date -r "$at" +%-H) * 60 + $(date -r "$at" +%-M) ));"; }
    gone() { sql "insert into usage_log(product_id,day,routine_id,created_at) values(1,'$(date -r "$at" +%Y-%m-%d)',1,${now}000);"; } ;;
  wrenchnote)
    title='Oil change for Civic' opens='Oil change' clock_hour=9
    seed() { sql "insert into vehicles(id,name) values(1,'Civic');"; }
    due() { sql "delete from reminders; insert into reminders(id,vehicle_id,title,interval_days,last_done_date) values(1,1,'Oil change',30,$(midnight -v+7d -v-30d));"; }
    gone() { sql "delete from reminders;"; } ;;
  housetally)
    title='Warranty ending soon' opens='Dishwasher' clock_hour=10
    seed() { sql "insert into rooms(id,name) select 90,'Kitchen' where not exists (select 1 from rooms where id=90);"; }
    due() { sql "delete from items; insert into items(id,room_id,name,warranty_expires,created_at) values(1,90,'Dishwasher',$(midnight -v+7d),$now);"; }
    gone() { sql "delete from items;"; } ;;
  *) echo "no story for $app"; exit 2 ;;
esac
# `soon N`: a whole minute N minutes from now, or the app's own hour.
[ -n "$clock_hour" ] && soon() { on_the_hour; }
# Wagebird holds its question from 10 PM until 8 AM, and this needs two hours.
if [ "$app" = wagebird ]; then h=$(date +%-H); if [ "$h" -ge 20 ] || [ "$h" -lt 8 ]; then
  say "not run: at night Wagebird holds its question until 8 AM. Run it between 8 AM and 8 PM."; echo 1 > "$out/status"; exit 1
fi; fi
wait_for() { echo $(( at - $(date +%s) + 90 )); }

if [ "${ONLY:-}" != settings ]; then # ONLY=settings: just the last part
# ---- Yes, then the app closed, then the reminder, then a tap.
fresh; soon 9; seed; due
sit allow test1Allow
# Nothing after this means much without it, and the waits are long.
if [ "$fails" != 0 ]; then rm -rf "$out/.dd"; held 1-not-allowed; echo "$fails" > "$out/status"; say "stopped here: it was never switched on"; exit 1; fi
xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1
held 1-allowed
want=$(date -u -r "$at" +%Y-%m-%dT%H:%MZ)
check "iOS holds it for the right minute" "$want" "$(head -1 "$out/pending-1-allowed.txt" | cut -d' ' -f1)"
n=$(wc -l < "$out/pending-1-allowed.txt" | tr -d ' ')
sit open-four-times testOpenAndClose TIMES=4
held 2-opened-again
check "opening the app again never doubles one" "$n" "$(wc -l < "$out/pending-2-opened-again.txt" | tr -d ' ')"
sit app-killed testWaitAndTap "TITLE=$title" SHOT=killed "WAIT=$(wait_for)" "OPENS=$opens" "NEVER_SAYS=$never"

# ---- The phone restarted before the time, the app not opened after.
if [ -z "$clock_hour" ]; then
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1; soon 9; due
  sit before-restart testOpenAndClose
  xcrun simctl shutdown "$udid"; sleep 5; boot
  held 3-after-restart
  sit after-restart testWaitAndTap "TITLE=$title" SHOT=restarted "WAIT=$(wait_for)" "OPENS=$opens" "NEVER_SAYS=$never"
fi

# ---- Changed, then gone.
xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1; soon 40; due; sit edited testOpenAndClose; held 4-edited
check "an edit moves it" "$(date -u -r "$at" +%Y-%m-%dT%H:%MZ)" "$(head -1 "$out/pending-4-edited.txt" | cut -d' ' -f1)"
gone; sit gone testOpenAndClose; held 5-gone
check "nothing left about it" 0 "$(grep -c "^$(date -u -r "$at" +%Y-%m-%dT%H:%MZ)" "$out/pending-5-gone.txt")"

fi

# ---- Don't Allow, then fixed in iPhone Settings.
fresh; soon 60; seed; due
sit deny test1Deny
held 6-denied
sit fix-in-settings test2FixInSettings "SETTINGS_TAB=$settings"
held 7-fixed
check "held again once it is allowed" "$(date -u -r "$at" +%Y-%m-%dT%H:%MZ)" "$(head -1 "$out/pending-7-fixed.txt" | cut -d' ' -f1)"

rm -rf "$out/.dd"
say "$fails failed"
echo "$fails" > "$out/status"
[ "$fails" = 0 ]
