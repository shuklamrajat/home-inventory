# Phone reminders: user stories, buttons and what can go wrong

Written 1 Jan 2027, before the code. Shared by all six apps. Reminders are
local notifications: made on the phone, by the phone. No server, no account,
no push token, nothing new leaves the device.

## What each app reminds about

| App | Reminder | When | Lock screen says |
|---|---|---|---|
| Stashbird | Next pump | When the next session is due (longer gap at night) | "It's time" / "Ready when you are." |
| Stashbird | Session check | N minutes into a running timer | "Checking in" / "Your timer is still running." |
| Wrenchnote | Service due by date | 7 days before, and on the day, 9 AM | "Oil change for Civic" / "Due in a week, on Mar 3." |
| Wrenchnote | Service due by distance | The day her own driving pace says it comes due, 9 AM | "Oil change for Civic" / "You're probably near 45,000 mi. Check the odometer." |
| Tipwell | Log tonight's tips | On the days she picks, at the time she picks, unless a shift is logged for that day | "How was your shift?" / "Log it while you remember." |
| Glowshelf | Routine | Each routine's own time, on days something is due, unless it is ticked | "Evening routine" / "4 steps tonight." |
| Glowshelf | Expiry | The day a product enters its warning window, and its last day, 10 AM | "Time to check your shelf" / "Lash mascara is good until Feb 3." |
| Wagebird | Forgotten clock-out | When a shift runs past her usual length plus an hour (10 h until we know it) | "Still on the clock?" / "Clock out, or fix the time if you've left." |
| Housetally | Warranty ending | 30 days and 7 days before the last day, 10 AM | "Warranty ending soon" / "Dishwasher: last day is Mar 3." |

Wagebird and Housetally were judgement calls. A forgotten clock-out makes the
pay figure wrong, which is the one thing Wagebird is for, so it earns one
reminder per shift. A warranty nobody claims in time is the reason to have
typed it in, so it earns two per item. Neither app gets a "come back" nudge.

## When we ask

Never at launch. The iPhone asks only once, so the app first shows its own
card, at the moment a reminder would be useful:

| App | The moment |
|---|---|
| Stashbird | The first session is saved (so there is a next pump), or the first timer runs |
| Wrenchnote | A service reminder exists |
| Tipwell | The first shift is logged |
| Glowshelf | A routine has steps, or a product has an expiry |
| Wagebird | She clocks in |
| Housetally | An item has a warranty end |

### The card ("Want a nudge?")
| Control | Does |
|---|---|
| Turn on reminders | iOS asks. Allow: the card closes with a small celebration and the plan goes to the phone. Don't Allow: the card closes; Settings shows "Off in iPhone Settings". |
| Not now | The card goes for 14 days, then may show once more. After a second "Not now" it never returns; Settings still has the switch. |
| Back | Leaves the screen as usual; the card is still there next time |

### Settings > Reminders
| State | Row shows | Tap does |
|---|---|---|
| Never asked | Switch off, "Tap to turn on" | iOS asks |
| On and allowed | Switch on, "Next: today at 4:10 PM" | Switch off: everything pending is removed |
| Turned off in the app | Switch off | Switch on, plan goes back to the phone |
| On in the app, denied in iOS | Switch off, "Notifications are off for Stashbird in iPhone Settings" and a button | **Open iPhone Settings** goes to this app's page. Coming back re-checks by itself, and the plan is sent if it is allowed now. |

Tapping a notification opens the app where the reminder can be acted on
(Today, Service, the routine, the item list), never a paywall or an ad.

## What could go wrong, written before the code

1. **App killed.** The phone holds the plan, not the app, so it still fires.
2. **Phone restarted.** iOS keeps pending local notifications. Checked on the simulator with a shutdown and boot.
3. **Time zone change.** "3 h after the last session" is a moment: it must fire at the same instant. "9 PM routine" is a wall-clock time: it must fire at 9 PM where the phone is now.
4. **Daylight saving.** Moments don't move. A wall-clock time that doesn't exist (2:30 AM on the spring night) must still fire once, and one that happens twice must fire once.
5. **Edited entry.** The old time must not fire as well as the new one.
6. **Deleted entry, Undo.** Delete removes it, Undo brings it back, once.
7. **Permission denied, then allowed in iPhone Settings.** The plan is sent when the app comes back, without another tap.
8. **Permission taken away later.** The switch must not keep saying "on".
9. **Night hours.** Stashbird uses the night gap, and "Quiet at night" holds a reminder until night ends. Wagebird holds its question from 10 PM until 8 AM. The other apps never fire outside 9 AM to 9 PM unless she picked the time.
10. **iOS keeps only 64 pending.** The 50 soonest are sent; the rest join as earlier ones pass, each time the app opens.
11. **Duplicates.** Every reminder has a fixed id, and a sync replaces the whole plan. Two syncs at once run one after the other, and the last plan wins.
12. **Already done.** A notification still sitting on the lock screen is cleared when the thing it asked for is done.
13. **Restore from backup, or a new phone.** The plan is rebuilt from the restored data. The permission is this phone's own.
14. **Clock set back, or a due time already past.** Nothing is scheduled for the past, and missed ones don't pile up.
15. **The phone part is missing or fails.** The app works as before, and Settings says reminders aren't available.
16. **Discretion.** Stashbird never names pumping or milk on the lock screen unless she turns on "Say what it's for".
17. **Someone stops using the app.** Repeating reminders are planned two weeks ahead, one by one, so an unused app goes quiet by itself.
18. **Just opened.** The data takes a moment to read. An empty plan in that moment must not clear what the phone holds or shows.
19. **A form half filled in when a notification is tapped.** The form stays; nothing typed is lost.

## Checking it on a real iOS

On a Mac, from the repository's root, with a clean checkout of the branch:

    tool/ios_reminders/mac_check.sh stashbird apps/pump_log
    tool/ios_reminders/mac_check.sh glowshelf apps/beauty_shelf

One after the other, not side by side: both use the same iPhone 17 and 13-inch
iPad Pro simulators already on the Mac. Reminders run first, then every story
on the iPhone, then on the iPad. Add `reminders`, `iphone` or `ipad` to run
one part. Needs Flutter, Xcode and Python 3; downloads nothing and stops with
a message if a package is missing. Don't use the simulator while it runs. It
removes this app and its test data from the simulator first.

Read `tool/test-output/mac-check/<app>/summary.txt`. `reminders/` holds the
pictures: `1_card_first`, `2_ios_asks`, `killed_1_shown`, `killed_2_opened`,
`restarted_1_shown`, `denied_2_app_says_so` to `denied_5_back`, and
`pending-*.txt`, which is what iOS itself was holding. The words on the lock
screen are in `killed.txt`. For a step that failed, `<step>.log` and
`<step>-failed.png` show what was on screen.

What to report back, for each app: all of `summary.txt`; for each FAIL, the
error in `<step>.log` and what `<step>-failed.png` shows; and for Stashbird
the words in `reminders/killed.txt`, and whether anything on the lock-screen
picture gives away what the app is for. The script works at any hour, changes
no setting on the Mac, and keeps it awake while it runs (the lid stays open).
If it says packages are missing, ask the Mac's owner before downloading them.
The step `fix-in-settings` was rewritten on 1 Jan and had not passed anywhere
by then, so a failure there may be the test and not the app.

## Uploading to TestFlight from that Mac

`tool/ios_reminders/mac_testflight.sh` builds one app, signs it and uploads it
to TestFlight, the same way the GitHub workflow does. It never sends anything
to App Review. It needs the App Store Connect key file (`AuthKey_23CY62U443.p8`),
Xcode, Flutter and about 4 GB free (`MIN_FREE_GB=3` lowers that). It installs
nothing, and removes its own certificate, profile and keychain when it ends.

    KEY_PATH=/path/to/AuthKey_23CY62U443.p8 \
      tool/ios_reminders/mac_testflight.sh stashbird apps/pump_log 200

Build numbers only go up, and an upload can't be taken back: one app at a time,
after its tests pass.
