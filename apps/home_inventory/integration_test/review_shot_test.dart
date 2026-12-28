// The picture Apple's reviewer sees of Housetally's purchase screen: the
// paywall as an iPhone draws it, at 1320x2868, with the store's $9.99 price.
// Run: flutter test integration_test/review_shot_test.dart -d linux \
//   --dart-define=SHOTS=<dir> --dart-define=SHOT_SIZE=1320x2868@3
//
// What could go wrong, written down before the code:
//   1. The picture shows Google Play's wording to Apple's reviewer.
//   2. It shows a price, trial or renewal term other than what is sold.
//   3. The Terms of Use or Privacy Policy link is missing from it.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/src/app.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-review-shot');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Housetally Pro review screenshot (iPhone)', (tester) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('home_inventory: Pro review screenshot', artifactRoot);
    final shots = StoreShots(tester)..usePhoneSize();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final d = E2eDriver(tester);
    // Only this screen's theme is told it runs on iOS; nothing global changes.
    final theme = buildAppTheme(inventoryConfig.seedColor, Brightness.light,
            accent: inventoryConfig.accentColor, gradientEnd: inventoryConfig.gradientEndColor)
        .copyWith(platform: TargetPlatform.iOS);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        appConfigProvider.overrideWithValue(inventoryConfig),
        storeGatewayProvider.overrideWithValue(FakeStoreGateway(price: r'$9.99')),
        linkOpenerProvider.overrideWithValue(RecordingLinkOpener()),
      ],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: theme, home: const PaywallScreen()),
    ));
    await d.waitFor(find.byKey(const Key('offer-pro_annual')));
    try {
      final all = await d.textsIn('paywall');
      log.check('1. Apple wording, no Google Play', true, all.contains('Apple Account') && !all.contains('Google Play'));
      log.check(r'2. the summary shows the 7-day trial and $9.99 a year', r'7 days free, then $9.99 a year.',
          await d.textOf('paywall-summary'));
      log.check('2. the terms say it renews yearly', true, (await d.textOf('paywall-terms')).contains('renews every year'));
      log.check('3. Terms of Use and Privacy Policy links are there', true,
          d.exists('paywall-terms-link') && d.exists('paywall-privacy-link'));
      await shots.take('pro_review');
    } finally {
      log.write();
    }
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/result.json');
  });
}
