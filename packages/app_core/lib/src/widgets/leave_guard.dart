import 'package:flutter/material.dart';

/// Asks before Back (the app bar arrow, Android's back gesture or iOS's
/// edge swipe) throws away edits that were never saved.
///
/// [dirty] is read on every build, so the screen must rebuild when what it
/// holds changes. A save that ends with Navigator.pop is not stopped: only
/// leaving without saving asks.
class LeaveGuard extends StatelessWidget {
  const LeaveGuard({
    super.key,
    required this.dirty,
    required this.child,
    this.title = 'Discard changes?',
    this.body = 'What you changed here won’t be saved.',
  });

  final bool dirty;
  final Widget child;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      if (await confirmDiscard(context, title: title, body: body) && context.mounted) {
        Navigator.of(context).pop();
      }
    },
    child: child,
  );
}

/// "Keep editing" or "Discard". True means leave without saving.
Future<bool> confirmDiscard(
  BuildContext context, {
  String title = 'Discard changes?',
  String body = 'What you changed here won’t be saved.',
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('discard-dialog'),
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(key: const Key('keep-editing'), onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
        FilledButton(key: const Key('discard'), onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
      ],
    ),
  );
  return r ?? false;
}

/// What a form holds right now, as one string, so a screen can tell whether
/// anything changed since it opened: `snapshot(...) != _opened`.
String formSnapshot(Iterable<Object?> values) => values.map((v) => v is TextEditingController ? v.text : '$v').join('\u0000');
