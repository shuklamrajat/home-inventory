// End-to-end: "Warranty ending soon", Housetally's reminder, in the real app
// over a real database, with a phone that keeps reminders the way iOS does.
// The closing, denying and clock-change stories all six apps share run in
// Stashbird's test and against real iOS in tool/ios_reminders.
//
// What could go wrong here, written before the code:
//   1. Ten things bought together ring ten times.
//   2. Moving a last day, or deleting the item, leaves the old one behind.
//   3. More items than iOS can hold (64): the soonest must be the ones kept,
//      and the rest must follow as those pass.
//   4. A warranty already over, or ending this week, rings at once.
//   5. Renaming an item leaves the old name on the phone.
//
// Worked by hand, today Jan 4, 2027. 30 and 7 days before, at 10 AM.
//   Dishwasher, bought 03/03/2025, 24 months -> ends Mar 3: Feb 1, Feb 24
//   Oven, same day                           -> joins it
//   Kettle ends Jan 20                       -> only Jan 13
//   Toaster ended Dec 1                      -> nothing
//   40 more, one every 30 days from Jul 1    -> 80 more; 50 are held
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:e2e_driver/reminder_world.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/src/app.dart';
import 'package:home_inventory/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('warranties: in time, once, and never more than the phone can hold', (tester) async {
    late final InventoryDb db;
    final w = ReminderWorld(
      tester,
      name: 'housetally: warranty ending soon',
      start: DateTime(2027, 1, 4, 12),
      artifacts: artifactRoot,
      app: () => const InventoryApp(),
      appOverrides: () => [
        appConfigProvider.overrideWithValue(inventoryConfig),
        inventoryDbProvider.overrideWithValue(db),
        inventoryRemindersOverride,
        attachmentsDirProvider.overrideWithValue(() async => Directory.systemTemp),
      ],
    );
    await w.setUp();
    db = InventoryDb(NativeDatabase(File('${w.root.path}/inventory.sqlite')));
    final d = w.d, log = w.log;

    Future<void> save() async {
      await d.tapKey('save-item');
      await d.waitUntil(() => !d.exists('save-item'), 'item saved');
      await w.settle();
    }

    Future<void> add(String name, {String? bought, String? months, String? ends}) async {
      await d.tapKey('add-item');
      await w.type('item-name', name);
      await d.tapKey('item-room');
      await d.pick('Kitchen');
      if (bought != null) await w.type('item-purchased', bought);
      if (months != null) await w.type('item-warranty-months', months);
      if (ends != null) await w.type('item-warranty-ends', ends);
      await save();
    }

    Future<int> idOf(String name) async => (await (db.select(db.items)..where((i) => i.name.equals(name))).getSingle()).id;

    try {
      await w.open();
      await d.tapKey('onboarding-skip');
      await d.skipTour();
      await add('Toaster', ends: '12/01/2026');
      log.check('a warranty that is over asks nothing [4]', '0 | false', '${w.phone.asked} | ${d.exists('reminder-card')}');
      await add('Dishwasher', bought: '03/03/2025', months: '24');
      log.check('one that is still running brings the card', true, d.exists('reminder-card'));
      await w.shots.take('01_card');
      await d.tapKey('reminder-yes');
      await w.settle();
      log.check('held: 30 and 7 days before', [
        '2027-02-01 10:00 Warranty ending soon / Dishwasher: last day is Mar 3.',
        '2027-02-24 10:00 Warranty ending soon / Dishwasher: last day is Mar 3.',
      ], w.heldLines());
      await add('Oven', ends: '03/03/2027');
      await add('Kettle', ends: '01/20/2027');
      log.check('bought together, said together; the kettle only once [1, 4]', [
        '2027-01-13 10:00 Warranty ending soon / Kettle: last day is Jan 20.',
        '2027-02-01 10:00 2 warranties end on Mar 3 / Dishwasher and Oven.',
        '2027-02-24 10:00 2 warranties end on Mar 3 / Dishwasher and Oven.',
      ], w.heldLines());

      await w.kill();
      w.pass(DateTime(2027, 1, 13, 10, 5));
      w.phone.tap(w.phone.shown.last.r, cold: true);
      await w.open();
      log.check('a tap opens Warranties', true, find.byKey(Key('warranty-${await idOf('Kettle')}')).hitTestable().evaluate().isNotEmpty);
      await w.shots.take('02_warranties');

      await d.tapKey('warranty-${await idOf('Oven')}');
      await w.type('item-name', 'Range');
      await w.type('item-warranty-ends', '04/10/2027');
      await save();
      log.check('a new name and a new last day: nothing of the old is left [2, 5]', [
        '2027-02-01 10:00 Warranty ending soon / Dishwasher: last day is Mar 3.',
        '2027-02-24 10:00 Warranty ending soon / Dishwasher: last day is Mar 3.',
        '2027-03-11 10:00 Warranty ending soon / Range: last day is Apr 10.',
        '2027-04-03 10:00 Warranty ending soon / Range: last day is Apr 10.',
      ], w.heldLines());
      await d.tapKey('warranty-${await idOf('Range')}');
      await d.tapKey('delete-item');
      await d.tapKey('confirm-ok');
      await w.settle();
      log.check('deleted: gone from the phone too [2]', 2, w.phone.held.length);

      // A whole house, written straight to the database as a restore does.
      final room = (await db.select(db.rooms).get()).first.id;
      await db.batch((b) => b.insertAll(db.items, [
            for (var i = 0; i < 40; i++)
              ItemsCompanion.insert(
                name: 'Thing ${i + 1}',
                roomId: room,
                createdAt: w.clock.now,
                warrantyExpires: Value(DateTime(2027, 7, 1 + 30 * i)),
              ),
          ]));
      await w.settle();
      String days() => '${w.phone.held.length}, ${ReminderWorld.when(w.phone.held.first.at)} to ${ReminderWorld.when(w.phone.held.last.at)}';
      // 2 for the dishwasher, then two for each thing in date order.
      final all = [
        for (var i = 0; i < 40; i++) ...[DateTime(2027, 7, 1 + 30 * i - 30, 10), DateTime(2027, 7, 1 + 30 * i - 7, 10)],
      ]..sort();
      log.check('82 to say, 50 held, the soonest [3]', '50, 2027-02-01 10:00 to ${ReminderWorld.when(all[47])}', days());
      await w.kill();
      w.pass(DateTime(2027, 3, 1, 9));
      await w.open();
      log.check('two have passed, two more move up [3]', '50, ${ReminderWorld.when(all[0])} to ${ReminderWorld.when(all[49])}', days());
      log.check('only what was due was shown', '2027-01-13 10:00 Warranty ending soon; 2027-02-01 10:00 Warranty ending soon; 2027-02-24 10:00 Warranty ending soon', w.shown());
    } finally {
      await w.finish(db.close);
    }
    w.verify();
  });
}
