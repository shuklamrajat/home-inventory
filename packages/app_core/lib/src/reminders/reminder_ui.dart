import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../format/phone_format.dart';
import '../settings/settings.dart';
import '../ui/brand.dart';
import '../ui/celebrate.dart';
import '../ui/motion.dart';
import '../ui/scene.dart';
import 'reminders.dart';

/// Keeps the phone in step with the plan. CoreApp wraps the app in it.
class ReminderHost extends ConsumerStatefulWidget {
  const ReminderHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<ReminderHost> createState() => _ReminderHostState();
}

class _ReminderHostState extends ConsumerState<ReminderHost> {
  AppLifecycleListener? _life;
  final _subs = <StreamSubscription<void>>[];

  @override
  void initState() {
    super.initState();
    final phone = ref.read(reminderPhoneProvider);
    // Back in front: time has passed, iPhone Settings may have changed.
    _life = AppLifecycleListener(onResume: _again);
    _subs
      ..add(phone.changes.listen((_) => _again()))
      ..add(phone.taps.listen((t) => ref.read(reminderTapProvider.notifier).set(t)));
    unawaited(phone.launchTap().then((t) {
      if (mounted && t != null && t.isNotEmpty) ref.read(reminderTapProvider.notifier).set(t);
    }, onError: (_) {}));
    ref.listenManual(reminderPlanProvider, (prev, next) {
      if (prev != next) unawaited(ref.read(reminderCenterProvider.notifier).sync());
    });
    Future.microtask(() {
      if (mounted) ref.read(reminderCenterProvider.notifier).sync();
    });
  }

  void _again() {
    if (!mounted) return;
    ref.read(reminderPulseProvider.notifier).beat();
    unawaited(ref.read(reminderCenterProvider.notifier).sync());
  }

  @override
  void dispose() {
    _life?.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Goes back to the first screen so a tapped reminder can open what it is
/// about. An unsaved form on the way stops it: what she was typing matters
/// more. Returns whether the first screen is showing.
bool backToHome(BuildContext context) {
  final nav = Navigator.of(context);
  while (nav.canPop()) {
    Route<dynamic>? top;
    nav.popUntil((r) {
      top = r;
      return true;
    });
    if (top?.popDisposition == RoutePopDisposition.doNotPop) return false;
    nav.pop();
  }
  return true;
}

/// A bell that swings when it appears and now and then after, with small
/// rings of sound and a spark. Drawn in the app's own colours.
void nudgeBellScene(Canvas c, Size s, SceneFrame f) {
  final u = s.shortestSide;
  final o = s.center(Offset(0, -u * 0.04));
  final pop = phase(f.intro, 0, 0.45, Curves.easeOutBack);
  // A swing that dies down: once in the intro, and once each loop.
  double swing(double t) => t <= 0 || t >= 1 ? 0 : math.sin(t * math.pi * 6) * (1 - t);
  final a = 0.42 * swing(phase(f.intro, 0.35, 1, Curves.linear)) + 0.3 * swing((f.loop * 2.2).clamp(0.0, 1.0));
  Ink2.glow(c, o, u * 0.5, f.brand.accent.withValues(alpha: 0.28 * pop));
  for (var i = 0; i < 2; i++) {
    final r = u * (0.34 + 0.07 * i);
    final alpha = (a.abs() * 2.2).clamp(0.0, 0.7) * (1 - i * 0.35);
    for (final side in [-1.0, 1.0]) {
      c.drawArc(Rect.fromCircle(center: o, radius: r), side < 0 ? math.pi - 0.45 : -0.45, 0.9, false, Ink2.stroke(f.scheme.primary.withValues(alpha: alpha), u * 0.025));
    }
  }
  c.save();
  c.translate(o.dx, o.dy - u * 0.24);
  c.rotate(a);
  c.scale(pop);
  final w = u * 0.19, h = u * 0.4;
  // Clapper, a beat behind the bell.
  c.drawCircle(Offset(-a * u * 0.14, h * 1.06), u * 0.045, Ink2.fill(f.brand.accent));
  final bell = Path()
    ..moveTo(-w * 1.25, h)
    ..cubicTo(-w * 0.85, h * 0.8, -w, h * 0.5, -w * 0.92, h * 0.36)
    ..cubicTo(-w * 0.8, h * 0.02, -w * 0.3, 0, 0, 0)
    ..cubicTo(w * 0.3, 0, w * 0.8, h * 0.02, w * 0.92, h * 0.36)
    ..cubicTo(w, h * 0.5, w * 0.85, h * 0.8, w * 1.25, h)
    ..close();
  c.drawPath(bell, Ink2.fill(f.brand.gradient.first));
  c.drawArc(Rect.fromLTRB(-w * 0.66, h * 0.14, w * 0.5, h * 0.9), math.pi, 0.9, false, Ink2.stroke(Colors.white.withValues(alpha: 0.45), u * 0.025));
  Ink2.rrect(c, Rect.fromCenter(center: Offset(0, h), width: w * 2.7, height: u * 0.05), u * 0.025, Ink2.fill(f.brand.gradient.last));
  c.drawCircle(Offset(0, -u * 0.015), u * 0.035, Ink2.fill(f.brand.gradient.last));
  c.restore();
  Ink2.sparkle(c, o + Offset(u * 0.3, -u * 0.26), u * 0.06 * pop * (0.7 + 0.3 * f.wave(0.2)), f.brand.accent);
}

/// The app's own question, shown where a reminder has just become useful.
/// Only "Turn on reminders" makes iOS ask its question, which it does once.
class ReminderCard extends ConsumerStatefulWidget {
  const ReminderCard({super.key, this.margin = const EdgeInsets.fromLTRB(12, 8, 12, 4)});
  final EdgeInsets margin;

  @override
  ConsumerState<ReminderCard> createState() => _ReminderCardState();
}

class _ReminderCardState extends ConsumerState<ReminderCard> {
  bool _busy = false;

  Future<void> _yes() async {
    setState(() => _busy = true);
    final on = await ref.read(reminderCenterProvider.notifier).turnOn();
    if (!mounted) return;
    setState(() => _busy = false);
    final name = ref.read(appConfigProvider).appName;
    if (on) celebrate(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(
          on ? 'Reminders are on. Change them any time in Settings.' : 'No reminders, then. If you change your mind, $name’s Settings has the switch.',
          key: const Key('reminder-answer'),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(reminderCenterProvider);
    final copy = ref.watch(appConfigProvider).reminders;
    final plan = ref.watch(reminderPlanProvider);
    final show = copy != null && plan.upcoming.isNotEmpty && ref.read(reminderCenterProvider.notifier).cardDue;
    final theme = Theme.of(context);
    final card = !show
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: widget.margin,
            child: Material(
              key: const Key('reminder-card'),
              // A light wash of the app's own colour: every app's text reads on it.
              color: Color.alphaBlend(theme.colorScheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.2 : 0.1), theme.colorScheme.surface),
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 14, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox.square(dimension: 76, child: AnimatedScene(paint: nudgeBellScene, loop: Duration(seconds: 7))),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(copy.cardTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text(copy.cardBody, style: theme.textTheme.bodyMedium),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilledButton(
                                key: const Key('reminder-yes'),
                                onPressed: _busy ? null : _yes,
                                child: const Text('Turn on reminders'),
                              ),
                              TextButton(
                                key: const Key('reminder-not-now'),
                                onPressed: _busy ? null : () => ref.read(reminderCenterProvider.notifier).notNow(),
                                child: const Text('Not now'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    if (Motion.reduced(context)) return card;
    return AnimatedSize(duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic, alignment: Alignment.topCenter, child: card);
  }
}

/// The Reminders rows in Settings: the switch, what comes next, and the way
/// out when iPhone Settings has them off.
class ReminderTiles extends ConsumerWidget {
  const ReminderTiles({super.key, this.extra = const []});

  /// The app's own choices (days, times), shown while reminders are on.
  final List<Widget> extra;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final copy = config.reminders;
    if (copy == null) return const SizedBox.shrink();
    final s = ref.watch(reminderCenterProvider);
    final n = ref.read(reminderCenterProvider.notifier);
    final f = PhoneFormat.current;
    final theme = Theme.of(context);
    final next = s.next;
    final String line;
    if (s.permission == ReminderPermission.unavailable) {
      line = 'Not available on this device';
    } else if (s.blocked) {
      line = 'Notifications are off for ${config.appName} in iPhone Settings';
    } else if (!s.on) {
      line = copy.what;
    } else if (next == null) {
      line = copy.nothingYet;
    } else {
      line = 'Next one: ${f.near(next, ref.watch(clockProvider)())}';
    }
    return Column(
      children: [
        SwitchListTile(
          key: const Key('settings-reminders'),
          secondary: Icon(s.on ? Icons.notifications_active_outlined : Icons.notifications_outlined),
          title: const Text('Reminders'),
          subtitle: Text(line, key: const Key('settings-reminders-line')),
          value: s.on,
          onChanged: s.permission == ReminderPermission.unavailable
              ? null
              : (v) async {
                  if (!v) return n.turnOff();
                  await n.turnOn();
                },
        ),
        if (s.blocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Container(
              key: const Key('reminders-blocked'),
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              decoration: BoxDecoration(color: BrandColors.of(context).warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(18)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('To get reminders, switch on Allow Notifications for ${config.appName} in iPhone Settings.', style: theme.textTheme.bodyMedium),
                  TextButton.icon(
                    key: const Key('reminders-open-settings'),
                    onPressed: n.openSettings,
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Open iPhone Settings'),
                  ),
                ],
              ),
            ),
          ),
        if (s.on) ...extra,
      ],
    );
  }
}
