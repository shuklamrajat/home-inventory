// iPhone and iPad only: the real iOS share sheet opens for a saved backup.
//
// What could go wrong, written down before the code:
//   1. On iPad the share sheet is a popover that must point at a spot on the
//      screen; without one iOS refuses it and the button does nothing (or the
//      app reports an error) for every export and backup.
//   2. The file handed to the sheet doesn't exist yet when the sheet opens.
// Every other test swaps the share sheet for a recorder; this one uses the
// real one. The iOS gate's video and stills show the sheet itself. It can't
// close the sheet, so it ends with the sheet open.
//
// Runs on the simulator from tool/ios_gate.sh; skipped elsewhere (Android's
// share sheet is opened by tool/device_e2e.py on the emulator).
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

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-share');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the real share sheet opens for a backup file', skip: !Platform.isIOS, (tester) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('home_inventory: real iOS share sheet', '$artifactRoot/share');
    final tmp = await Directory.systemTemp.createTemp('inv_share');
    final backups = Directory('${tmp.path}/backups');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = InventoryDb(NativeDatabase(File('${tmp.path}/inventory.sqlite')));
    final attDir = Directory('${tmp.path}/attachments')..createSync();
    final d = E2eDriver(tester);
    final errors = <Object>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = (e) => errors.add(e.exception);
    addTearDown(() => FlutterError.onError = oldOnError);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appConfigProvider.overrideWithValue(inventoryConfig),
          inventoryDbProvider.overrideWithValue(db),
          attachmentsDirProvider.overrideWithValue(() async => attDir),
          reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
          coreBackupDirProvider.overrideWithValue(() async => backups.create(recursive: true)),
          inventoryBackupOverride,
          // No fileSharerProvider override: the phone's own share sheet.
        ],
        child: const InventoryApp(),
      ),
    );
    await tester.pumpAndSettle();
    try {
      await d.tapKey('onboarding-skip');
      await d.waitFor(find.byKey(const Key('add-room')));
      await d.skipTour();
      await d.tapKey('open-settings');
      await d.tapKey('settings-backup');
      await d.tapKey('backup-save');
      // The sheet is iOS's own window; give it time to slide up.
      await Future<void>.delayed(const Duration(seconds: 5));
      await tester.pump();
      // Only the backup the button saved: the daily automatic one may be there too.
      final files = backups.existsSync()
          ? backups.listSync().whereType<File>().where((f) => f.path.contains('-manual-')).toList()
          : <File>[];
      log.check('the saved backup file was written before the sheet opened', 1, files.length);
      log.check('no error while opening the share sheet', <String>[], [for (final e in errors) '$e']);
      log.check('no error dialog in the app', false, d.exists('restore-refused'));
    } catch (e, st) {
      log.check('no exception', 'none', '$e\n$st');
    }
    log.write();
    FlutterError.onError = oldOnError;
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/share/result.json');
  });
}
