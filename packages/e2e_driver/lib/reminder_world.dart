import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'e2e_driver.dart';

/// Everything a reminder story needs around an app: a US iPhone-sized screen,
/// a clock to move, a phone that keeps reminders the way iOS does, and ways
/// to close the app, leave it and come back.
class ReminderWorld {
  ReminderWorld(this.tester, {required String name, required DateTime start, required this.app, required this.appOverrides, required String artifacts})
    : clock = TestClock(start),
      log = E2eLog(name, artifacts),
      d = E2eDriver(tester),
      shots = StoreShots(tester) {
    phone = FakeReminderPhone(clock.call);
  }

  final WidgetTester tester;
  final TestClock clock;
  final E2eLog log;
  final E2eDriver d;
  final StoreShots shots;

  /// The app's root widget, and what it overrides beyond the shared parts.
  final Widget Function() app;
  final List<Override> Function() appOverrides;
  late FakeReminderPhone phone;
  late final Directory root;
  late final SharedPreferences prefs;
  int _launch = 0;

  Future<void> setUp() async {
    expect(DateTime(2026, 1, 15).timeZoneOffset.inHours, -5, reason: 'run with TZ=America/New_York');
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (surface, ratio) = shotSurface;
    tester.view.physicalSize = shotsDir.isEmpty ? const Size(1206, 2622) : surface;
    tester.view.devicePixelRatio = shotsDir.isEmpty ? 3 : ratio;
    addTearDown(tester.view.reset);
    useUsPhone(tester);
    root = await Directory.systemTemp.createTemp('reminders');
    prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }

  /// Opens the app; the phone, the data and the settings are as they were.
  Future<void> open() async {
    _launch++;
    await tester.pumpWidget(KeyedSubtree(
      key: ValueKey(_launch),
      child: ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          reminderPhoneProvider.overrideWithValue(phone),
          clockProvider.overrideWithValue(clock.call),
          reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
          entitlementServiceProvider.overrideWithValue(LocalEntitlementService(prefs, allowDebugPurchase: true)),
          adsPlatformProvider.overrideWithValue(const NoAdsPlatform()),
          ...appOverrides(),
        ],
        child: app(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// Swiped away: no code of the app runs until the next [open].
  Future<void> kill() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }

  /// Time passes with the app closed or in the background.
  void pass(DateTime to) {
    clock.now = to;
    phone.passTime();
  }

  Future<void> awayAndBack({void Function()? meanwhile}) async {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    meanwhile?.call();
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle();
  }

  /// Lets real file and database work finish.
  Future<void> settle() async {
    await tester.pumpAndSettle();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
  }

  Future<void> type(String k, String v) async {
    FocusManager.instance.primaryFocus?.unfocus();
    tester.binding.focusedEditable = null;
    await tester.pump();
    await d.type(k, v);
  }

  static String _two(int n) => '$n'.padLeft(2, '0');
  static String when(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

  /// What the phone holds, as a person could read it.
  String held() => phone.held.map((r) => '${when(r.at)} ${r.title} / ${r.body}').join('; ');
  List<String> heldLines() => [for (final r in phone.held) '${when(r.at)} ${r.title} / ${r.body}'];
  String shown() => phone.shown.map((s) => '${when(s.at)} ${s.r.title}').join('; ');

  Future<void> finish(Future<void> Function() closeDb) async {
    log.inputs['shown'] = [for (final s in phone.shown) '${s.at} ${s.r}'];
    log.write();
    await kill();
    await closeDb().timeout(const Duration(seconds: 5), onTimeout: () {});
    await root.delete(recursive: true);
  }

  void verify() =>
      expect(log.failures, isEmpty, reason: log.failures.map((f) => '${f['name']}: want ${f['expected']}, got ${f['observed']}').join('\n'));
}
