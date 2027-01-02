import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'large_text.dart';
export 'large_text.dart';

/// Drives a running app by widget keys. Waits for real I/O (SQLite, files)
/// that pumpAndSettle alone does not wait for, and scrolls lazily built lists.
class E2eDriver {
  E2eDriver(this.tester);
  final WidgetTester tester;

  Future<void> waitFor(Finder f, {Duration timeout = const Duration(seconds: 15)}) =>
      waitUntil(() => f.evaluate().isNotEmpty, '$f', timeout: timeout);

  Future<void> waitUntil(bool Function() ok, String what, {Duration timeout = const Duration(seconds: 15)}) async {
    final end = DateTime.now().add(timeout);
    while (!ok()) {
      if (DateTime.now().isAfter(end)) throw StateError('Timed out waiting for $what');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  /// Waits for the first-run tour and skips it.
  Future<void> skipTour() async {
    final skip = find.byKey(const Key('tour-skip'));
    await waitFor(skip);
    await tester.tap(skip);
    await tester.pumpAndSettle();
  }

  /// The list a thumb would move: the biggest one that scrolls up and down.
  Finder get _mainList {
    final all = find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical).hitTestable();
    final some = all.evaluate().isEmpty ? find.byType(Scrollable) : all;
    var best = 0, area = -1.0;
    for (var i = 0; i < some.evaluate().length; i++) {
      final s = tester.getSize(some.at(i));
      if (s.width * s.height > area) (best, area) = (i, s.width * s.height);
    }
    return find.byWidget(some.evaluate().elementAt(best).widget);
  }

  /// Waits for something that may come up below the edge of the screen, as
  /// much does at larger text, scrolling to look for it.
  Future<void> waitSeen(String k) async {
    final f = find.byKey(Key(k));
    for (var i = 0; i < 8 && f.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 400));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (f.evaluate().isEmpty) {
        try {
          await reveal(f);
        } on StateError {
          // Not there yet.
        }
      }
    }
    await waitFor(f);
  }

  Future<void> reveal(Finder f) async {
    if (f.evaluate().isEmpty) {
      // From the top, most of a screen at a time.
      final state = tester.state<ScrollableState>(_mainList);
      // A long list only guesses the height of rows it hasn't drawn, so one
      // jump can land a little short of the top.
      for (var i = 0; i < 6 && state.position.pixels > 0; i++) {
        state.position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      for (var at = 0.0; f.evaluate().isEmpty; at += state.position.viewportDimension * 0.6) {
        state.position.jumpTo(at.clamp(0, state.position.maxScrollExtent).toDouble());
        await tester.pumpAndSettle();
        if (at >= state.position.maxScrollExtent) break;
      }
      if (f.evaluate().isEmpty) {
        final seen = find.byType(Text).hitTestable().evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(25).join(' | ');
        throw StateError('Not on this screen, top to bottom: ${f.describeMatch(Plurality.one)}. It shows: $seen. The list: ${state.position}');
      }
    }
    await tester.ensureVisible(f.first);
    await tester.pumpAndSettle();
  }

  Future<void> tap(Finder f, [String name = 'a tap']) async {
    // As in [type]: while the keyboard opens or closes, the list can drop the
    // button or move it out of reach. Scroll to it again until a tap would land.
    for (var i = 0; i < 4; i++) {
      await reveal(f);
      if (f.hitTestable().evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 400));
    }
    // A message bar still on screen can cover the button, as it would for a
    // person: they wait a moment or swipe it away, so do the same.
    final bars = find.byType(SnackBar);
    if (bars.evaluate().isNotEmpty && f.evaluate().isNotEmpty) {
      final target = tester.getRect(f.first);
      if (bars.evaluate().any((e) => tester.getRect(find.byWidget(e.widget)).overlaps(target))) {
        for (final m in find.byType(ScaffoldMessenger).evaluate()) {
          ((m as StatefulElement).state as ScaffoldMessengerState).removeCurrentSnackBar();
        }
        await tester.pumpAndSettle();
      }
    }
    await tester.tap(f.first);
    await tester.pumpAndSettle();
    LargeText.current?.glance('after $name');
  }

  Future<void> tapKey(String k) => tap(find.byKey(Key(k)), k);

  Future<void> type(String k, String text) async {
    final f = find.byKey(Key(k));
    final editable = find.descendant(of: f, matching: find.byType(EditableText));
    // On a phone the keyboard shrinks the form while it opens, and a list
    // drops fields that leave the screen; scroll to the field again until its
    // text box is really there.
    for (var i = 0; i < 4; i++) {
      await reveal(f);
      if (editable.evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.enterText(f, text);
    await tester.pump();
    LargeText.current?.glance('typing in $k');
  }

  /// What is typed in the field with key [k].
  Future<String> fieldText(String k) async {
    final f = find.byKey(Key(k));
    if (f.evaluate().isEmpty) await reveal(f);
    return tester.widget<TextField>(f).controller!.text;
  }

  Future<String> textOf(String k) async {
    final f = find.byKey(Key(k));
    if (f.evaluate().isEmpty) await reveal(f);
    return tester.widget<Text>(f).data!;
  }

  /// All Text strings inside the widget with key [k], joined by " | ".
  Future<String> textsIn(String k) async {
    final f = find.byKey(Key(k));
    if (f.evaluate().isEmpty) await reveal(f);
    return find
        .descendant(of: f, matching: find.byType(Text))
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .join(' | ');
  }

  /// Picks [label] from the open dropdown or menu.
  Future<void> pick(String label) => tap(find.text(label).last);

  bool exists(String k) => find.byKey(Key(k)).evaluate().isNotEmpty;
}

/// A phone set the US way: English, month first, 2:30 PM. The Linux test
/// machine reports a 24-hour clock, which a US iPhone doesn't.
void useUsPhone(WidgetTester tester) {
  tester.platformDispatcher
    ..localeTestValue = const Locale('en', 'US')
    ..alwaysUse24HourFormatTestValue = false;
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
}

/// The same story's backup as the first App Store version wrote it, kept in
/// integration_test/first_version. Restoring it instead of [own] proves that
/// people who saved one back then still get everything back. On a simulator
/// the file isn't there, and the story goes on with its own.
List<int> firstVersionBackup(String file, List<int> own) {
  final f = File('integration_test/first_version/$file');
  return f.existsSync() ? f.readAsBytesSync() : own;
}

/// Where the docked banner ad sits relative to the bottom navigation and the
/// floating button. Works with any ad: it measures, it doesn't know the ad.
class BannerLayout {
  BannerLayout(this.tester);
  final WidgetTester tester;

  Finder get _banner => find.byKey(const Key('ad-banner'));
  Finder get _nav => find.byType(NavigationBar);
  Finder get _fab => find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'DockedAdd'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));

  bool get bannerShown => _banner.evaluate().isNotEmpty;

  /// Space the dock takes above the navigation bar for an ad (0 when none
  /// shows). The Add button's own strip isn't counted.
  double get spaceAboveNav {
    final dock = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'AdDock');
    final add = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'DockedAdd');
    return tester.getSize(dock).height - tester.getSize(_nav).height - (add.evaluate().isEmpty ? 0 : tester.getSize(add).height);
  }

  /// Top of the navigation bar, in logical pixels from the top of the screen.
  double get navTop => tester.getTopLeft(_nav).dy;

  /// The whole banner is above the navigation bar, touching it.
  bool get bannerSitsOnNav {
    if (!bannerShown) return false;
    return (tester.getRect(_banner).bottom - navTop).abs() < 0.5;
  }

  /// The banner and the floating add button share no pixels.
  bool get bannerClearOfFab {
    if (!bannerShown || _fab.evaluate().isEmpty) return true;
    return !tester.getRect(_banner).overlaps(tester.getRect(_fab.first));
  }
}

/// Folder for store screenshots, set with --dart-define=SHOTS=<dir>. Empty
/// means a normal test run: no phone-size surface and no pictures.
const shotsDir = String.fromEnvironment('SHOTS');

/// Saves what is on screen now as a PNG at [path] (an E2E artifact).
Future<void> saveScreen(WidgetTester tester, String path) async {
  await tester.pumpAndSettle();
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

/// Screen for store screenshots, set with --dart-define=SHOT_SIZE=WxH@ratio
/// in physical pixels, for example 1320x2868@3 (iPhone 6.9") or
/// 2064x2752@2 (iPad 13"). Empty means 1080x1920 at 2.625x (Play).
const shotSizeSpec = String.fromEnvironment('SHOT_SIZE');

(Size, double) get shotSurface {
  if (shotSizeSpec.isEmpty) return (const Size(1080, 1920), 2.625);
  final m = RegExp(r'^(\d+)x(\d+)@([\d.]+)$').firstMatch(shotSizeSpec);
  if (m == null) throw ArgumentError('SHOT_SIZE must look like 1320x2868@3, got $shotSizeSpec');
  return (Size(double.parse(m[1]!), double.parse(m[2]!)), double.parse(m[3]!));
}

/// Phone-size store screenshots taken at chosen moments of an E2E run.
/// 1080 x 1920 pixels (411 x 731 logical at 2.625x), a size both stores take
/// for phones. When enabled, the whole E2E run happens at phone size, so its
/// checks also prove the layout works on a phone screen.
class StoreShots {
  StoreShots(this.tester) : _large = textScale != null && shotsDir.isNotEmpty ? LargeText(tester, shotsDir) : null;
  final WidgetTester tester;
  final LargeText? _large;
  final taken = <String>[];

  bool get enabled => shotsDir.isNotEmpty;

  void usePhoneSize() {
    if (!enabled) return;
    final (size, ratio) = shotSurface;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
  }

  /// Scrolls every visible list back to its top, then saves the screen.
  Future<void> take(String name) async {
    if (!enabled) return;
    // A passing snack bar from an earlier step would end up in the picture.
    for (final e in find.byType(ScaffoldMessenger).evaluate()) {
      ((e as StatefulElement).state as ScaffoldMessengerState).removeCurrentSnackBar();
    }
    for (final e in find.byType(Scrollable).evaluate()) {
      final pos = (e as StatefulElement).state as ScrollableState;
      if (pos.position.hasPixels) pos.position.jumpTo(pos.position.minScrollExtent);
    }
    await tester.pumpAndSettle();
    await _large?.read(name);
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    // The root layer already carries the view's own transform to physical
    // pixels, so capture the physical rectangle at ratio 1.
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize, pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$shotsDir/$name.png')..createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
    taken.add(name);
  }
}
