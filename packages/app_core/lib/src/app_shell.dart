import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phone_bridge/phone_bridge.dart';

import 'ads/ads.dart';
import 'config/app_config.dart';
import 'backup/core_backup.dart';
import 'format/phone_format.dart';
import 'format/phone_localizations.dart';
import 'onboarding/onboarding.dart';
import 'reminders/reminder_ui.dart';
import 'reminders/reminders.dart';
import 'settings/settings.dart';
import 'theme/app_theme.dart';
import 'tour/tour.dart';

/// Asks the phone how it writes dates and times. Null where it can't say;
/// then the language's country and the 24-hour switch decide.
final phoneRegionProvider = Provider<Future<PhoneFormat?> Function()>(
  (ref) => () async {
    final r = await PhoneBridge.instance.region();
    return r == null
        ? null
        : PhoneFormat.fromPatterns(
            r.datePattern,
            r.monthDayPattern,
            use24h: r.use24h,
            firstWeekday: r.firstWeekday == 1 ? DateTime.sunday : r.firstWeekday - 1,
          );
  },
);

/// Root widget every app uses: theme from settings, onboarding on first run,
/// then the app's own home screen with its guided tour on top. Starts the ads consent check on launch,
/// as Google asks (consent info is refreshed on every app start).
class CoreApp extends ConsumerStatefulWidget {
  const CoreApp({super.key, required this.home});
  final Widget home;

  @override
  ConsumerState<CoreApp> createState() => _CoreAppState();
}

class _CoreAppState extends ConsumerState<CoreApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();

  AppLifecycleListener? _life;
  StreamSubscription<void>? _phone;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(adsControllerProvider.notifier).start());
    // The daily automatic backup: at launch, and when the app goes to the
    // background, so the day's entries are in it. At most one a day.
    Future.microtask(_autoBackup);
    _life = AppLifecycleListener(onPause: _autoBackup, onResume: _askFormat);
    WidgetsBinding.instance.addObserver(this);
    _phone = ref.read(reminderPhoneProvider).changes.listen((_) => _askFormat());
    _askFormat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also runs when the phone's 24-hour switch flips.
    final d = View.of(context).platformDispatcher;
    final use24h = MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? d.alwaysUse24HourFormat;
    _use(_asked == null
        ? PhoneFormat.forCountry(d.locale.countryCode, use24h: use24h)
        : PhoneFormat(order: _asked!.order, separator: _asked!.separator, monthFirst: _asked!.monthFirst, firstWeekday: _asked!.firstWeekday, use24h: use24h));
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    didChangeDependencies();
    _askFormat();
  }

  PhoneFormat? _asked;

  Future<void> _askFormat() async {
    try {
      final f = await ref.read(phoneRegionProvider)();
      if (!mounted || f == null) return;
      _asked = f;
      _use(f);
    } catch (_) {
      // The country and the 24-hour switch already gave a good answer.
    }
  }

  /// Every date on screen is written again when the phone's style changes.
  void _use(PhoneFormat f) {
    if (f == PhoneFormat.current) return;
    PhoneFormat.current = f;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void again(Element e) {
        e
          ..markNeedsBuild()
          ..visitChildren(again);
      }

      (context as Element).visitChildren(again);
      setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _autoBackup() async {
    try {
      await ref.read(coreBackupProvider)?.maybeAutoBackup();
    } catch (_) {
      // A full phone, say. The Backup screen says when the last copy was made.
    }
  }

  @override
  void dispose() {
    _life?.dispose();
    _phone?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home;
    final config = ref.watch(appConfigProvider);
    final settings = ref.watch(coreSettingsProvider);
    final app = MaterialApp(
      navigatorKey: _navigatorKey,
      localizationsDelegates: [PhoneLocalizationsDelegate(PhoneFormat.current)],
      builder: (context, child) => TourLayer(navigatorKey: _navigatorKey, child: child!),
      title: config.appName,
      debugShowCheckedModeBanner: false,
      theme: _styled(
        config,
        buildAppTheme(
          config.seedColor,
          Brightness.light,
          accent: config.accentColor,
          gradientEnd: config.gradientEndColor,
        ),
        Brightness.light,
      ),
      darkTheme: _styled(
        config,
        buildAppTheme(
          config.seedColor,
          Brightness.dark,
          accent: config.accentColor,
          gradientEnd: config.gradientEndColor,
        ),
        Brightness.dark,
      ),
      themeMode: settings.themeMode,
      home: settings.onboardingDone ? home : const OnboardingScreen(),
    );
    return config.reminders == null ? app : ReminderHost(child: app);
  }
}

ThemeData _styled(AppConfig c, ThemeData t, Brightness b) => c.themeStyler?.call(t, b) ?? t;
