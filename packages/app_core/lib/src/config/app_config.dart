import 'package:flutter/material.dart';

import '../tour/tour.dart';
import '../ui/scene.dart';

/// Lets an app restyle the shared theme (fonts, surfaces, shapes) without
/// changing the other apps. Gets the built theme and returns the one to use.
typedef ThemeStyler = ThemeData Function(ThemeData base, Brightness brightness);

/// One onboarding page.
class OnboardingPage {
  const OnboardingPage({required this.icon, required this.title, required this.body, this.scene});
  final IconData icon;
  final String title;
  final String body;

  /// Animated illustration for the page. Falls back to [icon] when null.
  final ScenePaint? scene;
}

/// A feature that needs the paid tier. [id] is what code checks against.
class ProFeature {
  const ProFeature({required this.id, required this.title, required this.description});
  final String id;
  final String title;
  final String description;
}

/// How an app talks about its phone reminders.
class ReminderCopy {
  const ReminderCopy({required this.cardTitle, required this.cardBody, required this.what, required this.nothingYet});

  /// The card shown where a reminder has just become useful.
  final String cardTitle;
  final String cardBody;

  /// Under the switch while it is off: what the reminders are about.
  final String what;

  /// Under the switch while it is on and nothing is coming up.
  final String nothingYet;
}

/// Everything that makes one app different from another at the shell level.
class AppConfig {
  const AppConfig({
    required this.appName,
    required this.tagline,
    required this.seedColor,
    required this.onboarding,
    required this.proFeatures,
    required this.privacyPolicyUrl,
    this.accentColor,
    this.gradientEndColor,
    this.paywallScene,
    this.logo,
    this.tour = const [],
    this.themeStyler,
    this.version,
    this.reminders,
    this.androidPackage,
    this.storeProductId = 'pro_annual',
    this.maker = 'Devs at Widdle Studios',
    this.privacyNote =
        'Everything you enter stays on this device, and there is no account. '
        'Ads come from Google AdMob, which collects device data such as your '
        'IP address and advertising ID to show ads.',
  });

  final String appName;
  final String tagline;
  final Color seedColor;
  final List<OnboardingPage> onboarding;
  final List<ProFeature> proFeatures;

  /// Second brand colour, mixed into hero gradients and highlights.
  final Color? accentColor;

  /// Where hero gradients end (they start at [seedColor]). Null mixes in
  /// the accent.
  final Color? gradientEndColor;

  /// Illustration at the top of the paywall. Null uses the shared one.
  final ScenePaint? paywallScene;

  /// The app's logo, drawn on a 512x512 grid scaled to the canvas, with its
  /// own motion (see [SceneFrame]). Shown in onboarding and settings. Null
  /// shows a plain brand dot.
  final ScenePaint? logo;
  final String privacyNote;

  /// Null: the app has no phone reminders.
  final ReminderCopy? reminders;

  /// Shown under About, e.g. "0.1.0". Null hides it.
  final String? version;

  /// Play package name, for the store's manage-subscription page.
  final String? androidPackage;

  /// The Pro subscription's id in App Store Connect and Play. Apple needs
  /// it unique across the developer account, so each app has its own.
  final String storeProductId;

  /// Who makes the app, shown under About.
  final String maker;

  /// Stops of the guided tour over the home screen, in order. Empty means no
  /// tour.
  final List<TourStep> tour;

  /// Optional per-app restyle of the theme. Null keeps the shared look.
  final ThemeStyler? themeStyler;

  /// The public privacy policy. Play requires a link to it inside the app.
  final String privacyPolicyUrl;

  ProFeature feature(String id) => proFeatures.firstWhere((f) => f.id == id);
}
