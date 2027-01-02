// When the phone says a warranty is ending. Stories and failure modes:
// packages/app_core/docs/reminders.md.
import 'package:app_core/app_core.dart' show PhoneReminder, ReminderPlan;

/// 30 days before the last day, while there is time to book a repair, and 7
/// days before, the last good chance. Mid-morning.
ReminderPlan warrantyPlan({
  required Iterable<({String name, DateTime? ends})> items,
  required String Function(DateTime) day,
  required DateTime now,
}) {
  // Things bought together end together: one reminder for all of them.
  final byEnd = <DateTime, List<String>>{};
  for (final i in items) {
    final e = i.ends;
    if (e != null) byEnd.putIfAbsent(DateTime(e.year, e.month, e.day), () => []).add(i.name);
  }
  final upcoming = <PhoneReminder>[];
  final stillTrue = <String>{};
  for (final MapEntry(key: e, value: names) in byEnd.entries) {
    names.sort();
    for (final before in [30, 7]) {
      final at = DateTime(e.year, e.month, e.day - before, 10);
      final id = 'warranty-${e.year}-${e.month}-${e.day}-$before';
      if (!at.isAfter(now)) {
        stillTrue.add(id);
        continue;
      }
      upcoming.add(
        PhoneReminder.clock(
          id: id,
          at: at,
          title: names.length == 1 ? 'Warranty ending soon' : '${names.length} warranties end on ${day(e)}',
          body: names.length == 1 ? '${names.single}: last day is ${day(e)}.' : '${_list(names)}.',
          open: 'warranties',
        ),
      );
    }
  }
  return ReminderPlan(upcoming, stillTrue: stillTrue);
}

/// "Dishwasher and TV", "Dishwasher, Oven and 2 more".
String _list(List<String> n) => n.length == 2 ? '${n[0]} and ${n[1]}' : '${n[0]}, ${n[1]} and ${n.length - 2} more';
