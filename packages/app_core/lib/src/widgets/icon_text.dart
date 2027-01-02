import 'package:flutter/material.dart';

/// A small icon and its words. Unlike a Row, the words wrap to a second line
/// when they run out of room, so nothing is cut off at larger text sizes.
class IconText extends StatelessWidget {
  const IconText(this.text, {super.key, this.icon, this.iconSize = 14, this.gap = 4, this.color, this.style, this.textKey});
  final String text;
  final IconData? icon;
  final double iconSize;
  final double gap;
  final Color? color;
  final TextStyle? style;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final words = Text(text, key: textKey, style: style);
    if (icon == null) return words;
    final scale = MediaQuery.textScalerOf(context);
    final size = scale.scale(iconSize).clamp(iconSize, iconSize * 1.6);
    final row = Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        Padding(padding: EdgeInsetsDirectional.only(start: size + gap), child: words),
        Icon(icon, size: size, color: color),
      ],
    );
    // One word can't wrap, only break in the middle: it gets smaller instead.
    return text.contains(' ') ? row : FittedBox(fit: BoxFit.scaleDown, child: row);
  }
}
