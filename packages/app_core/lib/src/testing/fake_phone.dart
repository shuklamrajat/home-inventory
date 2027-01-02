import 'dart:async';

import '../reminders/reminders.dart';

/// A phone for end-to-end tests that keeps reminders the way iOS does:
/// - it asks once; after that only its Settings app changes the answer;
/// - it keeps reminders with the app closed and after a restart;
/// - it holds at most 64, the soonest, and drops the rest without a word;
/// - a moment stays put when the time zone changes, a wall-clock time moves;
/// - with notifications off, nothing shows, but nothing is forgotten;
/// - the same id replaces what was waiting.
/// One instance outlives app restarts in a test.
class FakeReminderPhone implements ReminderPhone {
  FakeReminderPhone(this.clock);
  final DateTime Function() clock;

  ReminderPermission state = ReminderPermission.notAsked;

  /// What the person taps when iOS asks.
  bool willAllow = true;
  int asked = 0;
  int settingsOpened = 0;

  /// The next hand-over fails, as when the phone is out of space.
  bool nextFails = false;

  /// When set, hand-overs wait for it: two changes can then overlap.
  Completer<void>? hold;

  final _held = <String, ({PhoneReminder r, DateTime setAt})>{};

  /// Everything that showed, in order, with when.
  final shown = <({PhoneReminder r, DateTime at})>[];

  /// What is on the lock screen now.
  final onLockScreen = <String>{};

  /// How many hand-overs the app made.
  int handOvers = 0;
  String? _launch;
  final _taps = StreamController<String>.broadcast();
  final _changes = StreamController<void>.broadcast();

  @override
  Future<ReminderPermission> permission() async => state;

  @override
  Future<ReminderPermission> ask() async {
    if (state == ReminderPermission.notAsked) {
      asked++;
      state = willAllow ? ReminderPermission.allowed : ReminderPermission.denied;
    }
    return state;
  }

  @override
  Future<void> replaceAll(List<PhoneReminder> plan, {required Set<String> keepShown}) async {
    final h = hold;
    if (h != null) await h.future;
    if (nextFails) {
      nextFails = false;
      throw StateError('the phone refused');
    }
    handOvers++;
    final ids = {for (final r in plan) r.id};
    _held.removeWhere((id, _) => !ids.contains(id));
    for (final r in plan) {
      _held[r.id] = (r: r, setAt: clock());
    }
    final soonest = _held.values.toList()..sort((a, b) => a.r.at.compareTo(b.r.at));
    for (final x in soonest.skip(64)) {
      _held.remove(x.r.id);
    }
    onLockScreen.removeWhere((id) => !keepShown.contains(id));
  }

  @override
  Future<Map<String, DateTime>> pending() async => {
    for (final e in _held.entries)
      if (e.value.r.at.isAfter(clock())) e.key: e.value.r.at,
  };

  /// The reminders held now, soonest first, as a person could read them.
  List<PhoneReminder> get held => [for (final v in _held.values) v.r]..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));

  /// Time passes up to now, the app open or not: due ones show.
  void passTime() {
    final now = clock();
    for (final r in held) {
      if (r.at.isAfter(now)) continue;
      _held.remove(r.id);
      if (state != ReminderPermission.allowed) continue;
      shown.add((r: r, at: r.at));
      onLockScreen.add(r.id);
    }
  }

  /// The person taps a notification. [cold] when the app was closed.
  void tap(PhoneReminder r, {bool cold = false}) {
    onLockScreen.remove(r.id);
    if (cold) {
      _launch = r.open;
    } else {
      _taps.add(r.open);
    }
  }

  /// Region, clock style or time zone changed in Settings.
  void changed() => _changes.add(null);

  @override
  Future<void> openSettings() async => settingsOpened++;
  @override
  Stream<String> get taps => _taps.stream;
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Future<String?> launchTap() async {
    final t = _launch;
    _launch = null;
    return t;
  }
}
