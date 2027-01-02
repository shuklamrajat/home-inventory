import 'package:flutter/material.dart';

/// Room for larger text. iPhone text goes to 135% in the ordinary sizes and
/// past 300% in the accessibility ones, so nothing that holds words has a
/// fixed size: fields that sit side by side stack, and a single figure in a
/// narrow column shrinks to fit rather than lose its last digit.
bool bigText(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.2;

/// Equal columns, or a stack once the text is large.
class SideBySide extends StatelessWidget {
  const SideBySide({super.key, required this.children, this.gap = 8, this.align = CrossAxisAlignment.start});
  final List<Widget> children;
  final double gap;
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) {
    if (!bigText(context)) {
      return Row(
        crossAxisAlignment: align,
        children: [
          for (final (i, c) in children.indexed) ...[if (i > 0) SizedBox(width: gap), Expanded(child: c)],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in children.indexed) ...[if (i > 0) SizedBox(height: gap + 6), c],
      ],
    );
  }
}

/// One figure on one line, made smaller only when its column is too narrow.
class FitOneLine extends StatelessWidget {
  const FitOneLine({super.key, required this.child, this.alignment = AlignmentDirectional.centerStart});
  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);
}

/// A wide control and the small ones beside it, which drop underneath once
/// the text is large.
class LeadAndRest extends StatelessWidget {
  const LeadAndRest({super.key, required this.lead, required this.rest, this.gap = 8});
  final Widget lead;
  final List<Widget> rest;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!bigText(context)) {
      return Row(
        children: [
          Expanded(child: lead),
          for (final w in rest) ...[SizedBox(width: gap), w],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        lead,
        SizedBox(height: gap),
        Wrap(spacing: gap, runSpacing: gap, children: rest),
      ],
    );
  }
}

/// A heading with a control after it, underneath once the text is large.
class HeadAndControl extends StatelessWidget {
  const HeadAndControl({super.key, required this.head, required this.control});
  final Widget head;
  final Widget control;

  @override
  Widget build(BuildContext context) => bigText(context)
      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head, const SizedBox(height: 8), control])
      : Row(children: [Expanded(child: head), control]);
}

/// A settings row with its choice on the right, or under the words once the
/// text is large: a menu beside them would leave room for a few letters.
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({super.key, this.leading, required this.title, this.subtitle, required this.choice, this.contentPadding, this.onTap});
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? contentPadding;
  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget choice;

  @override
  Widget build(BuildContext context) {
    if (!bigText(context)) return ListTile(onTap: onTap, contentPadding: contentPadding, leading: leading, title: title, subtitle: subtitle, trailing: choice);
    return ListTile(
      onTap: onTap,
      contentPadding: contentPadding,
      leading: leading,
      title: title,
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [?subtitle, choice]),
    );
  }
}
