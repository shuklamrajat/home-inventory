import 'package:flutter/material.dart';

import 'phone_format.dart';

/// At the end of a typed time: a clock to pick from and, on a 12-hour
/// phone, AM or PM while the time typed doesn't say. "2:30" alone reads as
/// morning, and this shows it, so a 2:30 in the afternoon is one tap away
/// instead of a wrong entry.
class ClockSuffix extends StatefulWidget {
  const ClockSuffix({super.key, required this.controller, this.onChanged, this.startAt = 8 * 60});
  final TextEditingController controller;
  final VoidCallback? onChanged;

  /// Where the picker opens when the field is empty, in minutes.
  final int startAt;

  @override
  State<ClockSuffix> createState() => _ClockSuffixState();
}

class _ClockSuffixState extends State<ClockSuffix> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_typed);
  }

  @override
  void didUpdateWidget(ClockSuffix old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_typed);
      widget.controller.addListener(_typed);
    }
  }

  void _typed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_typed);
    super.dispose();
  }

  void _set(int minute) {
    widget.controller.text = PhoneFormat.current.minute(minute);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final m = parseClock(widget.controller.text);
    final says = RegExp('[ap]', caseSensitive: false).hasMatch(widget.controller.text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!PhoneFormat.current.use24h && m != null && m < 13 * 60 && !says)
          Semantics(
            button: true,
            label: m < 720 ? 'AM. Change to PM' : 'PM. Change to AM',
            excludeSemantics: true,
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              onPressed: () => _set((m + 720) % 1440),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: Text(m < 720 ? 'AM' : 'PM', key: ValueKey(m < 720), style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        IconButton(
          tooltip: 'Pick a time',
          icon: const Icon(Icons.access_time),
          onPressed: () async {
            final at = m ?? widget.startAt;
            final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60));
            if (t != null) _set(t.hour * 60 + t.minute);
          },
        ),
      ],
    );
  }
}

/// At the end of a typed date: a calendar. Writes the date the phone's way.
class DateSuffix extends StatelessWidget {
  const DateSuffix({super.key, required this.controller, required this.first, required this.last, required this.today, this.onChanged});
  final TextEditingController controller;
  final DateTime first;
  final DateTime last;
  final DateTime today;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Pick a date',
    icon: const Icon(Icons.calendar_today_outlined),
    onPressed: () async {
      var at = PhoneFormat.current.parseInput(controller.text) ?? today;
      if (at.isBefore(first)) at = first;
      if (at.isAfter(last)) at = last;
      final d = await showDatePicker(context: context, initialDate: at, firstDate: first, lastDate: last);
      if (d == null) return;
      controller.text = PhoneFormat.current.input(d);
      onChanged?.call();
    },
  );
}
