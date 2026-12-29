// The time, Wi-Fi and battery must be readable: dark icons on the light theme,
// light icons on the dark one. They were once white on near-white.
import 'package:app_core/app_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_inventory/src/app.dart';

void main() {
  for (final b in Brightness.values) {
    testWidgets('status bar icons contrast with the ${b.name} theme', (tester) async {
      final base = buildAppTheme(inventoryConfig.seedColor, b, accent: inventoryConfig.accentColor, gradientEnd: inventoryConfig.gradientEndColor);
      await tester.pumpWidget(MaterialApp(theme: base, home: Scaffold(appBar: AppBar())));
      await tester.pumpAndSettle();
      expect(SystemChrome.latestStyle!.statusBarBrightness, b, reason: 'iOS');
      expect(SystemChrome.latestStyle!.statusBarIconBrightness, b == Brightness.dark ? Brightness.light : Brightness.dark, reason: 'Android');
    });
  }
}
