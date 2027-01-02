import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'e2e_driver.dart' show useUsPhone;

/// Any app test run with --dart-define=TEXT_SCALE=1.35 (iOS's largest
/// ordinary size) or 2 walks the same story with larger text, and every
/// screen it photographs is read for labels a person couldn't read.
///
/// How larger text goes wrong, listed before this was written:
///   1. A label is cut short with an ellipsis, or loses a line.
///   2. A word breaks in the middle ("Notificatio / ns").
///   3. A fixed-height box hides the bottom of the letters.
///   4. Text runs off the side of the screen.
///   5. A row overflows (Flutter's own error, which fails the test as usual).
///   6. A button is pushed out of reach (the story itself can't go on).
///   7. All of these below the first screenful, so each list is scrolled
///      to its end while reading.
const textScaleSpec = String.fromEnvironment('TEXT_SCALE');
double? get textScale => double.tryParse(textScaleSpec);

class LargeText {
  LargeText(this.tester, this.folder) {
    current = this;
    addTearDown(() => current = null);
    tester.platformDispatcher.textScaleFactorTestValue = textScale!;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // The widest times and dates are the US ones.
    useUsPhone(tester);
    addTearDown(() {
      File('$folder/text_problems.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync(found.isEmpty ? 'none at $textScaleSpec\n' : '${found.join('\n')}\n');
      if (found.isNotEmpty) fail('${found.length} labels can’t be read at $textScaleSpec:\n${found.join('\n')}');
    });
  }

  final WidgetTester tester;
  final String folder;
  final found = <String>{};
  final _seen = <String>{};

  /// The run being read, so the driver can glance at every screen it passes.
  static LargeText? current;

  /// What is on screen now, without scrolling.
  void glance(String where) => _readNow(where);

  Future<void> read(String screen) async {
    _readNow(screen);
    for (final e in find.byType(Scrollable).evaluate().toList()) {
      if (!e.mounted) continue;
      final s = (e as StatefulElement).state as ScrollableState;
      if (s.axisDirection != AxisDirection.down || !s.position.hasContentDimensions) continue;
      for (var i = 0; i < 40 && s.mounted && s.position.pixels < s.position.maxScrollExtent - 1; i++) {
        s.position.jumpTo((s.position.pixels + s.position.viewportDimension * 0.8).clamp(0, s.position.maxScrollExtent));
        await tester.pumpAndSettle();
        _readNow(screen);
      }
      if (s.mounted) s.position.jumpTo(s.position.minScrollExtent);
    }
    await tester.pumpAndSettle();
  }

  void _readNow(String screen) {
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    void visit(Element e, bool sideways) {
      if (e is StatefulElement && e.state is ScrollableState) {
        sideways = sideways || axisDirectionToAxis((e.state as ScrollableState).axisDirection) == Axis.horizontal;
      }
      final box = e is RenderObjectElement ? e.renderObject : null;
      if (box is RenderParagraph && box.attached && box.hasSize && box.size.width > 0) {
        final text = box.text.toPlainText(includePlaceholders: true);
        final icon = text.length <= 2 && text.runes.any((r) => r >= 0xE000 && r <= 0x10FFFF);
        if (!icon && text.trim().isNotEmpty) {
          final problem = _problem(box, text, sideways ? null : width);
          if (problem != null && _seen.add('$problem $text')) found.add('$screen: $problem: "${text.replaceAll('\n', ' / ')}"');
        }
      }
      if (box is RenderEditable && box.attached && box.hasSize && box.maxLines == 1) {
        final typed = box.text?.toPlainText() ?? '';
        if (typed.length <= 14 && box.getMaxIntrinsicWidth(double.infinity) > box.size.width + 1) found.add('$screen: doesn’t fit its field: "$typed"');
      }
      e.debugVisitOnstageChildren((c) => visit(c, sideways));
    }

    visit(tester.binding.rootElement!, false);
  }

  static String? _problem(RenderParagraph p, String text, double? width) {
    if (p.didExceedMaxLines) return 'cut short';
    if (p.getMinIntrinsicHeight(p.size.width) > p.size.height + 1) return 'letters cut off';
    // Words, and figures with their signs: "$36.82/h" is one thing to read.
    for (final w in RegExp(r'[$−-]?\p{N}[\p{L}\p{N}.,:/%]+|[\p{L}\p{N}.,:]{2,}', unicode: true).allMatches(text)) {
      final boxes = p.getBoxesForSelection(TextSelection(baseOffset: w.start, extentOffset: w.end));
      if (boxes.isNotEmpty && boxes.any((b) => (b.top - boxes.first.top).abs() > 4 && b.top > boxes.first.bottom - 4)) return 'word broken (${w[0]})';
    }
    if (width != null) {
      final r = MatrixUtils.transformRect(p.getTransformTo(null), Offset.zero & p.size);
      // The root transform is in physical pixels on some hosts; compare in
      // the paragraph's own terms.
      if (r.width > 0) {
        final scale = r.width / p.size.width;
        final root = p.getTransformTo(null).getMaxScaleOnAxis();
        final w = width * (scale > 1.5 && root > 1.5 ? root : 1);
        if (r.right > w + 2 || r.left < -2) return 'off the side';
      }
    }
    return null;
  }
}
