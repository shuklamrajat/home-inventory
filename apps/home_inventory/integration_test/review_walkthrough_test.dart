// The walkthrough recorded for Apple App Review (Guideline 2.1): a first-time
// user opens Housetally, adds two belongings with prices and warranties,
// checks the warranty list, buys Pro and makes the insurance report. tool/record_review.sh
// films the simulator while this runs.
//
// What could go wrong, written down before the code:
//   1. The video starts after the app has opened, so it doesn't show launch.
//      (The recorder starts as soon as the app's process exists, and the
//      first screen is held for a few seconds.)
//   2. It moves too fast for a reviewer to follow: every step is held.
//   3. Decorative loops keep the screen busy and the run never settles.
//   4. The data looks like test junk instead of a real week of work.
//   5. Pro is bought but never shown in use, which is what Apple asked for.
//   6. A step silently fails and the video shows something else: every step
//      is checked, and the run fails rather than recording a wrong video.
//
// The App Store's own purchase sheet can't appear on a simulator without a
// signed-in sandbox account, so the store answers here as a test store would.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/src/app.dart';
import 'package:home_inventory/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-walkthrough');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Housetally walkthrough for App Review', (tester) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('home_inventory: App Review walkthrough', artifactRoot);
    final tmp = await Directory.systemTemp.createTemp('home_inventory_walkthrough');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = InventoryDb(NativeDatabase(File('${tmp.path}/app.sqlite')));
    final store = FakeStoreGateway();
    final d = E2eDriver(tester);

    Future<void> hold([double seconds = 1.6]) async {
      final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await tester.pump();
      }
    }

    Future<void> step(String key) async {
      await d.tapKey(key);
      await hold(1.0);
    }

    Future<void> slowType(String key, String text) async {
      await d.type(key, text);
      await hold(0.6);
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        appConfigProvider.overrideWithValue(inventoryConfig),
        inventoryDbProvider.overrideWithValue(db),
        // On iPhone the real share sheet shows in the video; elsewhere none.
        if (!Platform.isIOS) fileSharerProvider.overrideWithValue(RecordingFileSharer()),
        exportDirProvider.overrideWithValue(() async => tmp),
        reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
        linkOpenerProvider.overrideWithValue(RecordingLinkOpener()),
        storeGatewayProvider.overrideWithValue(store),
      ],
      child: const InventoryApp(),
    ));
    await tester.pumpAndSettle();
    try {
      // 1. Launch: the welcome pages.
      await hold(3);
      log.check('opens on the welcome pages', true, d.exists('onboarding'));
      await step('onboarding-skip');
      await d.waitFor(find.byKey(const Key('add-room')));
      await hold(1.2);
      await d.skipTour();

      // 2 and 3. Two belongings, room by room, with prices and warranties.
      String monthsAgo(int n) {
        final now = DateTime.now();
        return DateTime(now.year, now.month - n, 1).toIso8601String().substring(0, 10);
      }

      Future<void> item(String name, String room, String price, String purchased, String months) async {
        await step('add-item');
        await slowType('item-name', name);
        await d.tapKey('item-room');
        await d.pick(room);
        await hold(0.8);
        await slowType('item-purchased', purchased);
        await slowType('item-price', price);
        await slowType('item-warranty-months', months);
        await hold(1.2);
        await step('save-item');
        await d.waitFor(find.byKey(const Key('add-item')));
        await hold(1.5);
      }

      await item('MacBook Pro 14', 'Office', '1999.00', monthsAgo(3), '12');
      await item('Lawn mower', 'Garage', '300', monthsAgo(14), '24');
      log.check('two items saved', 2, (await db.select(db.items).get()).length);
      await hold(2);

      // 4. Warranties: what is still covered.
      await step('tab-warranties');
      await hold(3);

      // 5. Pro: the paywall with the price and terms, then buying it.
      await step('open-settings');
      await hold(1.5);
      await step('settings-pro');
      await d.waitFor(find.byKey(const Key('offer-pro_annual')));
      await hold(3);
      await d.reveal(find.byKey(const Key('paywall-terms')));
      await hold(3);
      await step('offer-pro_annual');
      await d.waitUntil(() => container(tester).read(entitlementServiceProvider).isPro, 'Pro turned on');
      await hold(2);
      log.check('Pro is on after buying', true, container(tester).read(entitlementServiceProvider).isPro);
      if (find.byKey(const Key('paywall')).evaluate().isNotEmpty) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await hold(2);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await hold(1);

      // 6. A Pro feature in use: the insurance report.
      await step('export-menu');
      await hold(1);
      await step('export-pdf');
      log.check('the insurance report opened with no paywall', false, d.exists('paywall'));
      await hold(4);
    } finally {
      log.write();
    }
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/result.json');
    await tester.pumpWidget(const SizedBox.shrink());
    await db.close().timeout(const Duration(seconds: 5), onTimeout: () {});
  }, timeout: const Timeout(Duration(minutes: 6)));
}

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(InventoryApp)));
