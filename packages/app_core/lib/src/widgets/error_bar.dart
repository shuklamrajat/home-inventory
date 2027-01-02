import 'package:flutter/material.dart';

/// Why Save was refused, pinned under the title where the keyboard can't
/// cover it.
PreferredSizeWidget errorBar(BuildContext context, String e, {required Key key}) {
  final theme = Theme.of(context);
  final style = theme.textTheme.bodyMedium!.copyWith(color: theme.colorScheme.onErrorContainer);
  // As tall as the words need: what to check is at the end of the sentence.
  final words = TextPainter(text: TextSpan(text: e, style: style), textDirection: Directionality.of(context), textScaler: MediaQuery.textScalerOf(context))
    ..layout(maxWidth: MediaQuery.sizeOf(context).width - MediaQuery.paddingOf(context).horizontal - 32);
  final height = words.height + 24;
  words.dispose();
  return PreferredSize(
    preferredSize: Size.fromHeight(height.ceilToDouble()),
    child: Container(
      width: double.infinity,
      color: theme.colorScheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(e, key: key, style: style),
    ),
  );
}
