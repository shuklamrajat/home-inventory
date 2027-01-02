import 'package:app_core/app_core.dart' show PhoneFormat;

/// For file names and spreadsheets.
String isoDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// "Nov 20, 2026" or "20 Nov 2026": the phone's way.
String niceDate(DateTime d) => PhoneFormat.current.date(d);
