// End-to-end: a person backs up their rooms, items, photos and receipts,
// keeps going, then has to bring the backup back, and on the way tries files
// that must be refused.
//
// What could go wrong, written down before the code (the shared list is in
// packages/app_core/docs/backup-failure-modes.md):
//   1. The saved file has the items but not their photos and receipts.
//   2. Cancel on the preview still replaces the data.
//   3. Restore keeps items added after the backup, or leaves their photos on
//      the phone with nothing pointing at them.
//   4. A deleted item comes back without its photo (the file was gone).
//   5. A photo, another app's backup, an edited file, a file with a damaged
//      photo or one from a newer version is accepted and wipes the data.
//   6. No way back after restoring the wrong file (no safety copy).
//   7. The total on screen still shows the old value after a restore.
// Leaves result.json and the backup file that was restored (housetally-backup.json).
//
// Run: tool/run_e2e.sh
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/src/app.dart';
import 'package:home_inventory/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-backup');

class FakePhotoSource implements PhotoSource {
  int picks = 0;
  static const _colors = [
    Color(0xFF1E88E5),
    Color(0xFFE53935),
    Color(0xFF43A047),
    Color(0xFFFDD835),
    Color(0xFF8E24AA),
  ];

  @override
  Future<PickedImage?> pick({required bool camera}) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(const Rect.fromLTWH(0, 0, 160, 120), Paint()..color = _colors[picks % _colors.length]);
    c.drawCircle(Offset(30.0 + picks * 20, 60), 18, Paint()..color = const Color(0xFFFFFFFF));
    picks++;
    final img = await rec.endRecording().toImage(160, 120);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    return PickedImage(png!.buffer.asUint8List(), 'png');
  }
}

/// Picture files get random names, so the first version's backup holds other
/// ones than this run: call them 1, 2, 3 in the order the items hold them.
List<String> sameNames(List<String> state) {
  final name = RegExp(r'[0-9a-f-]{36}'), order = <String>[];
  for (final m in state.where((l) => l.startsWith('att')).expand(name.allMatches)) {
    if (!order.contains(m[0])) order.add(m[0]!);
  }
  return [
    for (final l in state)
      if (l.startsWith('files'))
        'files ${([for (final m in name.allMatches(l)) order.indexOf(m[0]!) + 1]..sort()).join(',')}'
      else
        l.replaceAllMapped(name, (m) => '${order.indexOf(m[0]!) + 1}'),
  ];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Housetally backup: items with photos, restore, refuse bad files, undo', (tester) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    Motion.ambient = false; // endless decorative loops would block pumpAndSettle
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('home_inventory: backup with photos, restore, refusals, undo', '$artifactRoot/backup');
    final tmp = await Directory.systemTemp.createTemp('inv_backup');
    final attDir = Directory('${tmp.path}/attachments')..createSync();
    final backups = Directory('${tmp.path}/backups');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = InventoryDb(NativeDatabase(File('${tmp.path}/inventory.sqlite')));
    final clock = TestClock(DateTime(2026, 11, 13, 20));
    final sharer = RecordingFileSharer();
    final photos = FakePhotoSource();
    Uint8List? toPick;
    final d = E2eDriver(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appConfigProvider.overrideWithValue(inventoryConfig),
          inventoryDbProvider.overrideWithValue(db),
          attachmentsDirProvider.overrideWithValue(() async => attDir),
          photoSourceProvider.overrideWithValue(photos),
          clockProvider.overrideWithValue(clock.call),
          fileSharerProvider.overrideWithValue(sharer),
          exportDirProvider.overrideWithValue(() async => tmp),
          reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
          coreBackupDirProvider.overrideWithValue(() async => backups.create(recursive: true)),
          coreBackupPickerProvider.overrideWithValue(() async => toPick),
          inventoryBackupOverride,
        ],
        child: const InventoryApp(),
      ),
    );
    await tester.pumpAndSettle();

    List<String> filesOnDisk() => attDir.listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
    Future<void> attach(String button) async {
      final before = filesOnDisk().length;
      await d.tapKey(button);
      await d.tapKey('pick-camera');
      await d.waitUntil(() => filesOnDisk().length == before + 1, 'stored photo');
    }

    Future<void> addItem(String name, String room, String price, List<String> files) async {
      await d.tapKey('tab-items');
      await d.tapKey('add-item');
      for (final f in files) {
        await attach(f);
      }
      await d.type('item-name', name);
      await d.tapKey('item-room');
      await d.pick(room);
      await d.type('item-price', price);
      await d.tapKey('save-item');
      await d.waitFor(find.byKey(const Key('add-item')));
    }

    Future<void> openBackup() async {
      await d.tapKey('open-settings');
      await d.tapKey('settings-backup');
      await d.waitFor(find.byKey(const Key('backup-save')));
    }

    Future<void> backHome() async {
      while (!d.exists('open-settings')) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    }

    Future<String> refusal(Uint8List bytes) async {
      toPick = bytes;
      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-refused')));
      final why = await d.textOf('restore-refused-reason');
      await d.tap(find.text('OK'));
      return why;
    }

    Future<List<String>> state() async => [
      for (final i in await db.select(db.items).get()) 'item ${i.id} ${i.name}',
      for (final a in await db.select(db.attachments).get()) 'att ${a.id} ${a.itemId} ${a.kind} ${a.fileName}',
      'files ${filesOnDisk().join(',')}',
    ];

    try {
      await d.tapKey('onboarding-skip');
      await d.waitFor(find.byKey(const Key('add-room')));
      await d.skipTour();
      await addItem('MacBook Pro 14', 'Office', '1999.00', ['add-photo', 'add-receipt']);
      await addItem('Road bike', 'Garage', '850.00', ['add-photo']);
      await d.tapKey('tab-rooms');
      final totalBefore = await d.textOf('total-value');
      log.check('home value before the backup', r'$2,849.00', totalBefore);
      log.check('three photos and receipts on the phone', 3, filesOnDisk().length);

      await openBackup();
      await d.tapKey('backup-save');
      await d.waitUntil(() => sharer.shared.length == 1, 'backup handed to the share sheet');
      final saved = log.keep(sharer.shared.single, 'housetally-backup.json');
      final doc = jsonDecode(saved.readAsStringSync()) as Map<String, dynamic>;
      final data = doc['data'] as Map<String, dynamic>;
      final tables = data['tables'] as Map;
      log.check('backup holds every table', ['rooms', 'items', 'attachments'], tables.keys.toList());
      log.check(
        'backup holds both items and three attachments',
        [2, 3],
        [(tables['items']['rows'] as List).length, (tables['attachments']['rows'] as List).length],
      );
      log.check(
        'backup carries every photo and receipt file',
        filesOnDisk(),
        (data['files'] as Map).keys.toList()..sort(),
      );
      final before = await state();
      await backHome();

      // Keep going: the bike is sold (deleted, its photo goes) and a lamp is added.
      clock.now = DateTime(2026, 11, 14, 9);
      final bike = (await db.select(db.items).get()).firstWhere((i) => i.name == 'Road bike');
      await d.tapKey('tab-items');
      await d.tap(find.byKey(Key('item-${bike.id}')));
      await d.tapKey('delete-item');
      await d.tapKey('confirm-ok');
      await d.waitFor(find.byKey(const Key('add-item')));
      await addItem('Floor lamp', 'Living room', '120.00', ['add-photo']);
      final afterMistake = await state();
      log.check('bike photo left the phone, lamp photo arrived', 3, filesOnDisk().length);

      await openBackup();
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 not a backup'));
      log.check('a PDF is refused', 'This isn’t a Housetally backup file.', await refusal(pdf));
      final other = Map<String, dynamic>.from(doc)
        ..['app'] = 'wrenchnote'
        ..['appName'] = 'Wrenchnote';
      log.check(
        'another app’s backup is refused, naming it',
        'This backup is from Wrenchnote, not Housetally.',
        await refusal(Uint8List.fromList(utf8.encode(jsonEncode(other)))),
      );
      final newer = Map<String, dynamic>.from(doc)..['schemaVersion'] = 99;
      log.check(
        'a backup from a newer version is refused',
        true,
        (await refusal(Uint8List.fromList(utf8.encode(jsonEncode(newer))))).contains('Update the app'),
      );
      final edited = saved.readAsStringSync().replaceFirst('"Road bike"', '"Road b1ke"');
      log.check(
        'an edited backup is refused',
        true,
        (await refusal(Uint8List.fromList(utf8.encode(edited)))).contains('damaged or was changed'),
      );
      // One photo's bytes damaged, with the outer checksum made to match: the
      // photo's own checksum still catches it.
      final hurt = jsonDecode(saved.readAsStringSync()) as Map<String, dynamic>;
      final hurtFiles = (hurt['data'] as Map)['files'] as Map;
      final first = hurtFiles.keys.first;
      final bytes = base64Decode(hurtFiles[first]['data'] as String)..[40] ^= 0xFF;
      hurtFiles[first]['data'] = base64Encode(bytes);
      hurt['sha256'] = sha256.convert(utf8.encode(jsonEncode(hurt['data']))).toString();
      log.check(
        'a backup with a damaged photo is refused',
        true,
        (await refusal(Uint8List.fromList(utf8.encode(jsonEncode(hurt))))).contains('photo in this backup is damaged'),
      );
      log.check('refused files changed nothing, on disk too', afterMistake, await state());

      // The same story as the first App Store version saved it.
      toPick = Uint8List.fromList(firstVersionBackup('housetally-0.2.0.json', saved.readAsBytesSync()));
      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-preview')));
      log.check(
        'preview counts what the file holds',
        'It holds 5 rooms, 2 items, 3 photos and receipts.',
        await d.textOf('restore-preview-counts'),
      );
      await d.tapKey('restore-cancel');
      log.check('Cancel changes nothing', afterMistake, await state());

      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-preview')));
      await d.tapKey('restore-confirm');
      await d.waitFor(find.byKey(const Key('backup-snack')));
      log.check('restore brings back the bike with its photo, and drops the lamp and its photo', sameNames(before), sameNames(await state()));
      log.check(
        'a safety copy of the replaced data was kept',
        true,
        backups.listSync().any((f) => f.uri.pathSegments.last.startsWith('housetally-safety-')),
      );
      await backHome();
      await d.tapKey('tab-rooms');
      await tester.pumpAndSettle();
      log.check('the home value redraws', totalBefore, await d.textOf('total-value'));

      await openBackup();
      final safety = backups.listSync().whereType<File>().firstWhere(
        (f) => f.uri.pathSegments.last.startsWith('housetally-safety-'),
      );
      await d.tap(
        find.descendant(
          of: find.byKey(Key('backup-row-${safety.uri.pathSegments.last}')),
          matching: find.text('Restore'),
        ),
      );
      await d.waitFor(find.byKey(const Key('restore-preview')));
      await d.tapKey('restore-confirm');
      await d.waitFor(find.byKey(const Key('backup-snack')));
      log.check('safety copy brings back the lamp and its photo', afterMistake, await state());
      await backHome();
    } catch (e, st) {
      log.check('no exception', 'none', '$e\n$st');
    }
    log.write();
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/backup/result.json');
  });
}
