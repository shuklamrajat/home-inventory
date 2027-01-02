import 'package:flutter/material.dart';

import '../ui/brand.dart';
import '../ui/motion.dart';

/// The Add button, in a strip of its own between the page and the bottom
/// bar. It used to float over the page, where it hid list rows and even an
/// empty page's own button. Here it covers nothing, at any text size.
///
/// Leave [onPressed] null to put the strip away, e.g. on a tab with nothing
/// to add, or while an empty page shows a bigger button for the same thing.
class DockedAdd extends StatelessWidget {
  const DockedAdd({super.key, required this.buttonKey, required this.icon, required this.label, required this.onPressed});
  final Key buttonKey;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final brand = BrandColors.of(context);
    final bar = onPressed == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: buttonKey,
                style: FilledButton.styleFrom(
                  backgroundColor: brand.gradient.last,
                  foregroundColor: brand.onBrand,
                  minimumSize: const Size(0, 52),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                ),
                icon: Icon(icon),
                label: Text(label, textAlign: TextAlign.center),
                onPressed: onPressed,
              ),
            ),
          );
    if (Motion.reduced(context)) return bar;
    return AnimatedSize(duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic, alignment: Alignment.bottomCenter, child: bar);
  }
}
