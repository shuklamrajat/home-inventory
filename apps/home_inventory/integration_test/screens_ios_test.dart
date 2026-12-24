// iPhone and iPad: pictures of the main screens at the device's real size.
//
// The iOS simulator shows only a "Test starting..." placeholder while a test
// drives the app, so the gate's own stills can't show the screens. This test
// renders each screen to a PNG from inside the app instead, at whatever size
// the device is (no phone-size override), so iPad layouts are seen as iPad.
//
// What could go wrong, written down before the code:
//   1. A screen overflows or squashes on the iPad's wide screen, or the
//      iPhone's notch hides the top of it.
//   2. A screen throws while drawing at a size the desktop tests never use.
// Each picture is a check: the screen drew with no Flutter error.
// Saved under ARTIFACT_DIR/screens/<n>_<name>.png. Skipped off iOS.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:home_inventory/src/app.dart';
import 'package:home_inventory/src/data/repository.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-screens');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('main screens at the real device size', skip: !Platform.isIOS && !const bool.fromEnvironment('FORCE_SCREENS'), (
    tester,
  ) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('home_inventory: main screens at device size', '$artifactRoot/screens');
    final tmp = await Directory.systemTemp.createTemp('screens');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final d = E2eDriver(tester);
    final errors = <String>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = (e) => errors.add(e.exceptionAsString());
    addTearDown(() => FlutterError.onError = oldOnError);
    var n = 0;
    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      n++;
      final file = '$artifactRoot/screens/${n.toString().padLeft(2, '0')}_$name.png';
      await saveScreen(tester, file);
      log.check(
        '$name: drawn at ${tester.view.physicalSize.width.round()}x${tester.view.physicalSize.height.round()} with no error',
        <String>[],
        [...errors],
      );
      errors.clear();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    final db = InventoryDb(NativeDatabase(File('${tmp.path}/inventory.sqlite')));
    final attDir = Directory('${tmp.path}/attachments')..createSync();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appConfigProvider.overrideWithValue(inventoryConfig),
          inventoryDbProvider.overrideWithValue(db),
          attachmentsDirProvider.overrideWithValue(() async => attDir),
          reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
          coreBackupDirProvider.overrideWithValue(() async => Directory('${tmp.path}/b').create()),
          inventoryBackupOverride,
        ],
        child: const InventoryApp(),
      ),
    );
    await tester.pumpAndSettle();
    try {
      await shot('welcome');
      await d.tapKey('onboarding-skip');
      await d.waitFor(find.byKey(const Key('add-room')));
      await d.skipTour();
      for (final it in [
        ('MacBook Pro 14', 'Office', '1999.00', '2027-03-01'),
        ('Road bike', 'Garage', '850.00', ''),
        ('Samsung TV 65', 'Living room', '1299.99', '2027-01-10'),
      ]) {
        await d.tapKey('tab-items');
        await d.tapKey('add-item');
        await d.type('item-name', it.$1);
        await d.tapKey('item-room');
        await d.pick(it.$2);
        await d.type('item-price', it.$3);
        if (it.$4.isNotEmpty) await d.type('item-warranty-ends', it.$4);
        await d.tapKey('save-item');
        await d.waitFor(find.byKey(const Key('add-item')));
      }
      await d.tapKey('tab-rooms');
      await shot('rooms');
      await d.tapKey('tab-items');
      await shot('items');
      await d.tapKey('tab-warranties');
      await shot('warranties');
      await d.tapKey('tab-items');
      await d.tapKey('add-item');
      await shot('new_item');
      await d.tap(find.byType(BackButton).first);
      await d.tapKey('open-settings');
      await shot('settings');
      await d.tapKey('settings-backup');
      await shot('backup');
      await back();
      await back();
    } catch (e, st) {
      log.check('no exception', 'none', '$e\n$st');
    }
    log.write();
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/screens/result.json');
  });
}
