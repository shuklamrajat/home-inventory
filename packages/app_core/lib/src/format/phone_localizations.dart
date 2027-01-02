import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'phone_format.dart';

/// Makes Flutter's own date picker write and read dates the phone's way.
/// (Its words stay English, like the rest of the app.)
class PhoneLocalizations extends DefaultMaterialLocalizations {
  const PhoneLocalizations(this.f);
  final PhoneFormat f;

  @override
  String formatCompactDate(DateTime date) => f.input(date);
  @override
  DateTime? parseCompactDate(String? inputString) => inputString == null ? null : f.parseInput(inputString);
  @override
  String get dateHelpText => f.inputHint.toLowerCase();
  @override
  String get dateSeparator => f.separator;
  @override
  String formatMediumDate(DateTime date) => f.weekdayDate(date);
  @override
  String formatShortDate(DateTime date) => f.date(date);
  @override
  String formatShortMonthDay(DateTime date) => f.monthDay(date);
  @override
  String formatFullDate(DateTime date) => '${f.longWeekdayDate(date)}, ${date.year}';
  @override
  String formatMonthYear(DateTime date) => DateFormat('MMMM yyyy').format(date);

  /// 0 = Sunday.
  @override
  int get firstDayOfWeekIndex => f.firstWeekday % 7;
}

class PhoneLocalizationsDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const PhoneLocalizationsDelegate(this.f);
  final PhoneFormat f;

  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<MaterialLocalizations> load(Locale locale) => SynchronousFuture(PhoneLocalizations(f));
  @override
  bool shouldReload(PhoneLocalizationsDelegate old) => old.f != f;
}
