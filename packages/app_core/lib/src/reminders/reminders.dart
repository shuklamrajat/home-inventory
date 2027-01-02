import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phone_bridge/phone_bridge.dart';

import '../settings/settings.dart';

// Phone reminders. Stories and failure modes: docs/reminders.md.
//
// Each app works out a [ReminderPlan] from its data. The [ReminderCenter]
// makes the phone hold exactly that plan, whenever the data, the settings,
// the permission or the phone's clock changes.

/// One reminder in an app's plan.
@immutable
class PhoneReminder {
  /// At a moment, e.g. 3 hours after the last session. It doesn't move when
  /// the phone changes time zone.
  const PhoneReminder.moment({required this.id, required this.at, required this.title, required this.body, this.open = ''}) : floats = false;

  /// At a wall-clock time, e.g. 9 PM. It follows the phone to a new zone.
  const PhoneReminder.clock({required this.id, required this.at, required this.title, required this.body, this.open = ''}) : floats = true;

  /// Names the thing and the time it is for, so that the same reminder is
  /// never held twice and an old one can be told from a new one.
  final String id;
  final DateTime at;
  final bool floats;
  final String title;
  final String body;
  final String open;

  @override
  String toString() => '$id@${at.toIso8601String()} "$title" "$body"';

  @override
  bool operator ==(Object other) =>
      other is PhoneReminder && other.id == id && other.at == at && other.floats == floats && other.title == title && other.body == body && other.open == open;

  @override
  int get hashCode => Object.hash(id, at, floats, title, body, open);
}

/// Everything an app wants the phone to hold now.
@immutable
class ReminderPlan {
  const ReminderPlan(this.upcoming, {this.stillTrue = const {}}) : ready = true;
  const ReminderPlan._loading() : upcoming = const [], stillTrue = const {}, ready = false;
  static const none = ReminderPlan([]);

  /// The data isn't read yet, as in the first moments after opening. The
  /// phone keeps what it has: an empty plan would take a reminder she has
  /// just tapped off the lock screen.
  static const loading = ReminderPlan._loading();

  final bool ready;

  final List<PhoneReminder> upcoming;

  /// Ids of reminders already shown that still hold. Any other notification
  /// of ours is taken off the lock screen.
  final Set<String> stillTrue;

  @override
  bool operator ==(Object other) => other is ReminderPlan && other.ready == ready && listEquals(other.upcoming, upcoming) && setEquals(other.stillTrue, stillTrue);

  @override
  int get hashCode => Object.hash(ready, Object.hashAll(upcoming), Object.hashAllUnordered(stillTrue));
}

enum ReminderPermission {
  /// Not an iPhone, or the phone didn't answer.
  unavailable,
  notAsked,
  denied,
  allowed,
}

/// The phone's side. Tests swap in one that behaves like iOS.
abstract class ReminderPhone {
  Future<ReminderPermission> permission();
  Future<ReminderPermission> ask();
  Future<void> replaceAll(List<PhoneReminder> plan, {required Set<String> keepShown});

  /// What the phone itself says it will show, by id.
  Future<Map<String, DateTime>> pending();
  Future<void> openSettings();
  Stream<String> get taps;
  Future<String?> launchTap();

  /// The time zone, region or clock style changed.
  Stream<void> get changes;
}

class IosReminderPhone implements ReminderPhone {
  const IosReminderPhone();
  static PhoneBridge get _b => PhoneBridge.instance;

  static ReminderPermission _of(String? s) => switch (s) {
    'notAsked' => ReminderPermission.notAsked,
    'denied' => ReminderPermission.denied,
    'allowed' => ReminderPermission.allowed,
    _ => ReminderPermission.unavailable,
  };

  @override
  Future<ReminderPermission> permission() async => _of(await _b.permission());
  @override
  Future<ReminderPermission> ask() async => _of(await _b.askPermission());
  @override
  Future<void> replaceAll(List<PhoneReminder> plan, {required Set<String> keepShown}) => _b.replaceAll([
    for (final r in plan) BridgeReminder(id: r.id, at: r.at, floats: r.floats, title: r.title, body: r.body, open: r.open),
  ], keepDelivered: keepShown);
  @override
  Future<Map<String, DateTime>> pending() => _b.pending();
  @override
  Future<void> openSettings() => _b.openSettings();
  @override
  Stream<String> get taps => _b.taps;
  @override
  Future<String?> launchTap() => _b.launchTap();
  @override
  Stream<void> get changes => _b.changes;
}

final reminderPhoneProvider = Provider<ReminderPhone>((ref) => const IosReminderPhone());

/// The app's plan, from its current data. Each app overrides it.
final reminderPlanProvider = Provider<ReminderPlan>((ref) => ReminderPlan.none);

/// Goes up when the plan must be worked out again although no data changed:
/// the app came back to the front, or the phone's time zone changed. An
/// app's plan watches it.
final reminderPulseProvider = NotifierProvider<ReminderPulse, int>(ReminderPulse.new);

class ReminderPulse extends Notifier<int> {
  @override
  int build() => 0;
  void beat() => state++;
}

/// What a tapped notification asked to open, until the app has opened it.
final reminderTapProvider = NotifierProvider<ReminderTap, String?>(ReminderTap.new);

class ReminderTap extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String v) => state = v;
  void done() => state = null;
}

/// iOS keeps the 64 soonest and silently drops the rest; staying under it
/// keeps the choice ours.
const maxPendingReminders = 50;

/// What is sent to the phone: nothing from the past, each id once, the
/// soonest first, at most [maxPendingReminders].
List<PhoneReminder> readyForPhone(List<PhoneReminder> upcoming, DateTime now) {
  final byId = <String, PhoneReminder>{for (final r in upcoming) if (r.at.isAfter(now)) r.id: r};
  final out = byId.values.toList()..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id));
  return out.take(maxPendingReminders).toList();
}

@immutable
class ReminderState {
  const ReminderState({this.permission = ReminderPermission.unavailable, this.wanted, this.pending = const {}, this.checked = false});
  final ReminderPermission permission;

  /// The switch in the app: null until the person has chosen.
  final bool? wanted;

  /// What the phone says it holds.
  final Map<String, DateTime> pending;

  /// The phone has answered at least once.
  final bool checked;

  bool get on => wanted != false && permission == ReminderPermission.allowed;

  /// Turned on here, but off in iPhone Settings.
  bool get blocked => wanted != false && permission == ReminderPermission.denied;
  DateTime? get next => pending.isEmpty ? null : pending.values.reduce((a, b) => a.isBefore(b) ? a : b);

  ReminderState copyWith({ReminderPermission? permission, bool? wanted, Map<String, DateTime>? pending}) =>
      ReminderState(permission: permission ?? this.permission, wanted: wanted ?? this.wanted, pending: pending ?? this.pending, checked: true);
}

class ReminderCenter extends Notifier<ReminderState> {
  static const wantedKey = 'reminders.wanted';
  static const _snoozedKey = 'reminders.card_not_now_ms';
  static const _snoozesKey = 'reminders.card_not_now_count';

  ReminderPhone get _phone => ref.read(reminderPhoneProvider);
  Future<void> _last = Future.value();
  bool _queued = false;

  @override
  ReminderState build() => ReminderState(wanted: ref.watch(sharedPrefsProvider).getBool(wantedKey));

  /// Asks the phone where things stand and makes it hold the current plan.
  /// Calls made while one is running share a single run after it, which
  /// reads the newest plan, so the last change always wins.
  Future<void> sync() {
    if (_queued) return _last;
    _queued = true;
    return _last = _last.then((_) async {
      _queued = false;
      if (!ref.mounted) return;
      try {
        await _run();
      } catch (e) {
        // The app works without reminders; the next change tries again.
        debugPrint('reminders: $e');
      }
    });
  }

  Future<void> _run() async {
    final permission = await _phone.permission();
    if (!ref.mounted) return;
    final plan = ref.read(reminderPlanProvider);
    if (permission == ReminderPermission.unavailable) {
      state = state.copyWith(permission: permission, pending: const {});
      return;
    }
    if (!plan.ready) {
      state = state.copyWith(permission: permission, pending: await _phone.pending());
      return;
    }
    final on = state.wanted != false && permission == ReminderPermission.allowed;
    final send = on ? readyForPhone(plan.upcoming, ref.read(clockProvider)()) : const <PhoneReminder>[];
    await _phone.replaceAll(send, keepShown: on ? plan.stillTrue : const {});
    final pending = await _phone.pending();
    if (ref.mounted) state = state.copyWith(permission: permission, pending: pending);
  }

  /// The person said yes, on the card or the switch. Asks iOS if it never
  /// has. Returns whether reminders are on now.
  Future<bool> turnOn() async {
    await _setWanted(true);
    if (await _phone.permission() == ReminderPermission.notAsked) await _phone.ask();
    await sync();
    return state.on;
  }

  Future<void> turnOff() async {
    await _setWanted(false);
    await sync();
  }

  Future<void> _setWanted(bool v) async {
    await ref.read(sharedPrefsProvider).setBool(wantedKey, v);
    state = state.copyWith(wanted: v);
  }

  Future<void> openSettings() => _phone.openSettings();

  /// "Not now" on the card: quiet for 14 days, and for good the second time.
  Future<void> notNow() async {
    final p = ref.read(sharedPrefsProvider);
    await p.setInt(_snoozedKey, ref.read(clockProvider)().millisecondsSinceEpoch);
    await p.setInt(_snoozesKey, (p.getInt(_snoozesKey) ?? 0) + 1);
    state = state.copyWith();
  }

  /// Whether to show the card: reminders would do something now, iOS has
  /// never asked, and the person hasn't turned them down.
  bool get cardDue {
    if (state.permission != ReminderPermission.notAsked || state.wanted == false) return false;
    final p = ref.read(sharedPrefsProvider);
    final times = p.getInt(_snoozesKey) ?? 0;
    if (times >= 2) return false;
    final last = p.getInt(_snoozedKey);
    return last == null || ref.read(clockProvider)().difference(DateTime.fromMillisecondsSinceEpoch(last)).inDays >= 14;
  }
}

final reminderCenterProvider = NotifierProvider<ReminderCenter, ReminderState>(ReminderCenter.new);
