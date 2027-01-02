import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// The order of day, month and year in a short date.
enum DateOrder { mdy, dmy, ymd }

/// How this phone writes dates and times. The US writes Nov 20 and 2:30 PM,
/// the UK 20 Nov and 14:30; every screen asks here instead of choosing.
/// Stored data and CSV files never use it: they stay YYYY-MM-DD and 24-hour.
@immutable
class PhoneFormat {
  const PhoneFormat({this.order = DateOrder.mdy, this.separator = '/', this.monthFirst = true, this.use24h = false, this.firstWeekday = DateTime.sunday});

  final DateOrder order;
  final String separator;

  /// "Nov 20" rather than "20 Nov".
  final bool monthFirst;
  final bool use24h;

  /// DateTime.monday ... DateTime.sunday.
  final int firstWeekday;

  static const us = PhoneFormat();
  static const uk = PhoneFormat(order: DateOrder.dmy, monthFirst: false, use24h: true, firstWeekday: DateTime.monday);

  /// The phone's format now. CoreApp keeps it in step with the phone.
  static PhoneFormat current = us;

  /// From iOS's own patterns, for example "M/d/yy" and "d MMM".
  factory PhoneFormat.fromPatterns(String date, String monthDay, {required bool use24h, required int firstWeekday}) {
    final d = date.indexOf(RegExp('d')), m = date.indexOf(RegExp('[ML]')), y = date.indexOf(RegExp('[yu]'));
    final order = y >= 0 && y < m && y < d ? DateOrder.ymd : (m < d ? DateOrder.mdy : DateOrder.dmy);
    final sep = RegExp(r'[/.\-]').firstMatch(date)?.group(0) ?? '/';
    return PhoneFormat(
      order: order,
      separator: sep,
      monthFirst: monthDay.indexOf(RegExp('[ML]')) < monthDay.indexOf('d'),
      use24h: use24h,
      firstWeekday: firstWeekday,
    );
  }

  /// Where the phone can't be asked (tests on a computer): by country.
  factory PhoneFormat.forCountry(String? country, {required bool use24h}) {
    const monthFirst = {'US', 'PH', 'PR', 'GU', 'VI', 'AS', 'FM', 'PW', 'MH'};
    const yearFirst = {'CA', 'CN', 'JP', 'KR', 'TW', 'HU', 'LT', 'MN'};
    final c = (country ?? 'US').toUpperCase();
    final order = monthFirst.contains(c) ? DateOrder.mdy : (yearFirst.contains(c) ? DateOrder.ymd : DateOrder.dmy);
    return PhoneFormat(
      order: order,
      separator: order == DateOrder.ymd ? '-' : '/',
      monthFirst: order != DateOrder.dmy,
      use24h: use24h,
      firstWeekday: const {'US', 'CA', 'JP', 'PH', 'IN', 'MX', 'BR', 'KR', 'TW', 'IL', 'ZA'}.contains(c) ? DateTime.sunday : DateTime.monday,
    );
  }

  String _md(String month) => monthFirst ? '$month d' : 'd $month';

  /// "Nov 20" or "20 Nov".
  String monthDay(DateTime d) => DateFormat(_md('MMM')).format(d);

  /// "November 20".
  String longMonthDay(DateTime d) => DateFormat(_md('MMMM')).format(d);

  /// "Nov 20, 2026" or "20 Nov 2026".
  String date(DateTime d) => DateFormat(monthFirst ? 'MMM d, yyyy' : 'd MMM yyyy').format(d);

  /// "Fri, Nov 20" or "Fri 20 Nov".
  String weekdayDate(DateTime d) => DateFormat(monthFirst ? 'EEE, MMM d' : 'EEE d MMM').format(d);

  /// "Friday, Nov 20".
  String longWeekdayDate(DateTime d) => DateFormat(monthFirst ? 'EEEE, MMM d' : 'EEEE d MMM').format(d);

  /// "Friday, November 20".
  String fullDay(DateTime d) => DateFormat(monthFirst ? 'EEEE, MMMM d' : 'EEEE d MMMM').format(d);

  /// "Fri, Nov 20, 2026" or "Fri 20 Nov 2026".
  String weekdayDateYear(DateTime d) => DateFormat(monthFirst ? 'EEE, MMM d, yyyy' : 'EEE d MMM yyyy').format(d);

  /// The year only when it isn't this one.
  String weekdayDateNear(DateTime d, DateTime now) => d.year == now.year ? weekdayDate(d) : weekdayDateYear(d);

  /// For a form field: "11/20/2026", "20/11/2026" or "2026-11-20".
  String input(DateTime d) {
    final day = d.day.toString().padLeft(2, '0'), mo = d.month.toString().padLeft(2, '0'), y = '${d.year}';
    return switch (order) {
      DateOrder.mdy => [mo, day, y],
      DateOrder.dmy => [day, mo, y],
      DateOrder.ymd => [y, mo, day],
    }.join(separator);
  }

  /// "MM/DD/YYYY", to say how to type a date.
  String get inputHint => switch (order) {
    DateOrder.mdy => ['MM', 'DD', 'YYYY'],
    DateOrder.dmy => ['DD', 'MM', 'YYYY'],
    DateOrder.ymd => ['YYYY', 'MM', 'DD'],
  }.join(separator);

  /// Reads what people type: "11/20/2026", "11-20-26", "11 20 2026", and
  /// always "2026-11-20". Null when it isn't a real date.
  DateTime? parseInput(String text) {
    final p = text.trim().split(RegExp(r'[\s/.\-]+'));
    if (p.length != 3 || p.any((s) => s.isEmpty || int.tryParse(s) == null)) return null;
    final n = [for (final s in p) int.parse(s)];
    final (int y, int m, int d) = p[0].length == 4
        ? (n[0], n[1], n[2])
        : switch (order) {
            DateOrder.mdy => (n[2], n[0], n[1]),
            DateOrder.dmy => (n[2], n[1], n[0]),
            DateOrder.ymd => (n[0], n[1], n[2]),
          };
    final yLen = p[0].length == 4 || order == DateOrder.ymd ? p[0].length : p[2].length;
    if (yLen != 2 && yLen != 4) return null;
    final year = yLen == 2 ? 2000 + y : y;
    final out = DateTime(year, m, d);
    return out.year == year && out.month == m && out.day == d ? out : null;
  }

  /// "2:30 PM" or "14:30". Built by hand: newer date data puts a narrow
  /// space before PM that some fonts draw as a box.
  String time(DateTime t) => minute(t.hour * 60 + t.minute);

  /// The same, from minutes after midnight.
  String minute(int m) {
    final h = m ~/ 60 % 24, mm = (m % 60).toString().padLeft(2, '0');
    if (use24h) return '${h.toString().padLeft(2, '0')}:$mm';
    return '${h % 12 == 0 ? 12 : h % 12}:$mm ${h < 12 ? 'AM' : 'PM'}';
  }

  String dateTime(DateTime t) => '${date(t)}, ${time(t)}';

  /// "today at 4:10 PM", "tomorrow at 9:00 AM", "Fri, Nov 20 at 9:00 AM".
  String near(DateTime t, DateTime now) {
    final days = DateTime.utc(t.year, t.month, t.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final day = switch (days) {
      0 => 'today',
      1 => 'tomorrow',
      _ => weekdayDateNear(t, now),
    };
    return '$day at ${time(t)}';
  }

  /// "Today, 2:30 PM", "Yesterday, 9:00 AM", "Friday, 9:00 AM", then the date.
  String past(DateTime t, DateTime now) {
    final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
    return switch (days) {
      0 => 'Today, ${time(t)}',
      1 => 'Yesterday, ${time(t)}',
      > 1 && < 7 => '${DateFormat.EEEE().format(t)}, ${time(t)}',
      _ => dateTime(t),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is PhoneFormat &&
      other.order == order &&
      other.separator == separator &&
      other.monthFirst == monthFirst &&
      other.use24h == use24h &&
      other.firstWeekday == firstWeekday;

  @override
  int get hashCode => Object.hash(order, separator, monthFirst, use24h, firstWeekday);
}

/// Reads a typed time: "6", "06:00", "6:30", "1830", "6am", "6:30 pm",
/// "12am". Minutes after midnight, or null.
int? parseClock(String input) {
  final s = input.trim().toLowerCase().replaceAll(RegExp(r'[.\s\u202f\u00a0]'), '');
  final m = RegExp(r'^(\d{1,2})(?::?(\d{2}))?(am|pm|a|p)?$').firstMatch(s);
  if (m == null) return null;
  var h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2) ?? '0');
  final ap = m.group(3);
  if (min > 59) return null;
  if (ap != null) {
    if (h < 1 || h > 12) return null;
    if (h == 12) h = 0;
    if (ap.startsWith('p')) h += 12;
  } else if (h > 23) {
    return null;
  }
  return h * 60 + min;
}
