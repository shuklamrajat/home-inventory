/// The few things the apps need from the iPhone itself: local reminders
/// (made on the phone, no server) and how the phone writes dates and times.
/// On any other platform every call answers "not available".
library;

import 'dart:async';

import 'package:flutter/services.dart';

/// How the phone writes dates and times, from Settings > General >
/// Language & Region and the 24-Hour Time switch.
class PhoneRegion {
  const PhoneRegion({required this.datePattern, required this.monthDayPattern, required this.use24h, required this.firstWeekday});

  /// The short date, for example "M/d/yy" or "dd/MM/yyyy".
  final String datePattern;

  /// Month name and day, for example "MMM d" or "d MMM".
  final String monthDayPattern;
  final bool use24h;

  /// 1 = Sunday ... 7 = Saturday, as iOS counts.
  final int firstWeekday;
}

/// One reminder for the phone to hold.
class BridgeReminder {
  const BridgeReminder({required this.id, required this.at, required this.floats, required this.title, required this.body, this.open = ''});
  final String id;

  /// The local time it is for.
  final DateTime at;

  /// True for a wall-clock time ("9 PM wherever I am"), false for a moment.
  final bool floats;
  final String title;
  final String body;

  /// What a tap should open, in the app's own words.
  final String open;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'body': body,
    'open': open,
    if (floats) ...{'y': at.year, 'mo': at.month, 'd': at.day, 'h': at.hour, 'mi': at.minute} else 'atMs': at.millisecondsSinceEpoch,
  };
}

class PhoneBridge {
  PhoneBridge._() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'tapped':
          _taps.add(call.arguments as String? ?? '');
        case 'phoneChanged':
          _changes.add(null);
      }
    });
  }
  static final PhoneBridge instance = PhoneBridge._();
  static const _channel = MethodChannel('widdle/phone_bridge');

  final _taps = StreamController<String>.broadcast();
  final _changes = StreamController<void>.broadcast();

  /// What each tapped notification asked to open, while the app runs.
  Stream<String> get taps => _taps.stream;

  /// The time zone, region or 24-hour setting changed while the app runs.
  Stream<void> get changes => _changes.stream;

  Future<T?> _ask<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  /// "notAsked", "denied", "allowed", or null where there is no iPhone.
  Future<String?> permission() => _ask('permission');

  /// Shows Apple's own question (only the first time) and returns the answer.
  Future<String?> askPermission() => _ask('askPermission');

  /// Makes the phone hold exactly [plan], and takes notifications off the
  /// lock screen unless their id is in [keepDelivered].
  Future<void> replaceAll(List<BridgeReminder> plan, {Set<String> keepDelivered = const {}}) =>
      _ask<void>('replaceAll', {'plan': [for (final r in plan) r.toMap()], 'keep': keepDelivered.toList()});

  /// What the phone will really show, and when: id to time.
  Future<Map<String, DateTime>> pending() async {
    final m = await _ask<Map<Object?, Object?>>('pending') ?? const {};
    return {for (final e in m.entries) e.key! as String: DateTime.fromMillisecondsSinceEpoch(e.value! as int)};
  }

  /// Ids showing on the lock screen or in Notification Center now.
  Future<List<String>> delivered() async => (await _ask<List<Object?>>('delivered') ?? const []).cast<String>();

  /// This app's page in the iPhone's Settings.
  Future<void> openSettings() => _ask<void>('openSettings');

  /// What the notification that opened the app asked for. Answers once.
  Future<String?> launchTap() => _ask('launchTap');

  Future<PhoneRegion?> region() async {
    final m = await _ask<Map<Object?, Object?>>('region');
    if (m == null) return null;
    return PhoneRegion(
      datePattern: m['date']! as String,
      monthDayPattern: m['monthDay']! as String,
      use24h: m['use24h']! as bool,
      firstWeekday: m['firstWeekday']! as int,
    );
  }
}
