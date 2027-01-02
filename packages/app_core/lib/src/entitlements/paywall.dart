import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ads/ads.dart';
import '../config/app_config.dart';
import '../settings/links.dart';
import '../settings/settings.dart';
import '../ui/brand.dart';
import '../ui/celebrate.dart';
import '../ui/core_scenes.dart';
import '../ui/motion.dart';
import '../ui/scene.dart';
import 'entitlements.dart';

/// Returns true when the person has Pro. Otherwise opens the paywall
/// (highlighting [featureId]) and returns whether they upgraded there.
Future<bool> requirePro(BuildContext context, WidgetRef ref, String featureId) async {
  if (isProNow(ref)) return true;
  final upgraded = await Navigator.of(context)
      .push<bool>(MaterialPageRoute(builder: (_) => PaywallScreen(highlightFeatureId: featureId)));
  return upgraded ?? false;
}

const storeUnreachable = "The store can't be reached right now, so Pro can't be bought. "
    'Check your connection and try again.';

/// Apple's standard licence agreement, which these apps use as their Terms
/// of Use.
final termsOfUseUrl = Uri.parse('https://www.apple.com/legal/internet-services/itunes/dev/stdeula/');

/// The first line of every Pro screen.
const noAdsFeature = ProFeature(id: 'no_ads', title: 'No ads', description: 'Every banner goes, on every screen.');

class PaywallScreen extends ConsumerStatefulWidget {
  const PaywallScreen({super.key, this.highlightFeatureId});
  final String? highlightFeatureId;

  @override
  ConsumerState<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends ConsumerState<PaywallScreen> {
  List<ProOffer>? _offers;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final o = await ref.read(entitlementServiceProvider).offers();
    if (!mounted) return;
    setState(() {
      _offers = o;
      _message = o.isEmpty ? storeUnreachable : null;
    });
  }

  Future<void> _buy(ProOffer offer) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await ref.read(entitlementServiceProvider).purchase(offer);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (outcome) {
      case PurchaseOutcome.purchased:
        celebrate(context);
        Navigator.of(context).pop(true);
      case PurchaseOutcome.cancelled:
        break;
      case PurchaseOutcome.unavailable:
        setState(() => _message = storeUnreachable);
      case PurchaseOutcome.failed:
        setState(() => _message = 'The purchase did not go through. You were not charged.');
      case PurchaseOutcome.pending:
        setState(() => _message = 'Waiting for approval. Pro turns on by itself as soon as the store confirms it.');
    }
  }

  Future<void> _restore() async {
    setState(() => _busy = true);
    final ok = await ref.read(entitlementServiceProvider).restore();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = ok ? null : 'No previous purchase found for this store account.';
    });
    if (ok) {
      celebrate(context);
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appConfigProvider);
    final theme = Theme.of(context);
    final brand = BrandColors.of(context);
    final offers = _offers ?? const <ProOffer>[];
    final best = offers.firstOrNull;
    final ios = theme.platform == TargetPlatform.iOS || theme.platform == TargetPlatform.macOS;
    // What people ask for most comes first. An app without ads can't offer it.
    final features = [
      if (ref.watch(adsPlatformProvider).supported) noAdsFeature,
      ...config.proFeatures,
    ];
    final account = ios ? 'Apple Account' : 'Google Play account';
    return Scaffold(
      key: const Key('paywall'),
      appBar: AppBar(title: Text('${config.appName} Pro')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [brand.accent.withValues(alpha: 0.16), brand.gradient.first.withValues(alpha: 0.04)],
              ),
            ),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                SizedBox(
                  height: 190,
                  child: AnimatedScene(paint: config.paywallScene ?? proGemScene, aspectRatio: 1.6),
                ),
                Text('Unlock everything', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  best == null
                      ? (ref.watch(adsPlatformProvider).supported ? 'Every feature, no ads.' : 'Every feature, unlocked.')
                      : best.freeTrialDays != null
                      ? '${best.freeTrialDays} days free, then ${best.price ?? best.priceLabel} a year.'
                      : ref.watch(adsPlatformProvider).supported
                      ? 'Every feature, no ads, ${best.price ?? best.priceLabel} a year.'
                      : 'Every feature, ${best.price ?? best.priceLabel} a year.',
                  key: const Key('paywall-summary'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, f) in features.indexed)
            Appear(
              index: i,
              child: ListTile(
                key: Key('pro-feature-${f.id}'),
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: f.id == widget.highlightFeatureId ? brand.linear : null,
                    color: f.id == widget.highlightFeatureId ? null : theme.colorScheme.primaryContainer,
                  ),
                  child: Icon(
                    f.id == widget.highlightFeatureId ? Icons.star_rounded : Icons.check_rounded,
                    color: f.id == widget.highlightFeatureId ? brand.onBrand : theme.colorScheme.primary,
                  ),
                ),
                title: Text(
                  f.title,
                  style: f.id == widget.highlightFeatureId
                      ? const TextStyle(fontWeight: FontWeight.w800)
                      : const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(f.description),
              ),
            ),
          const SizedBox(height: 16),
          if (_offers == null) const Center(child: CircularProgressIndicator()),
          for (final o in offers)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: o == best
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: brand.linear,
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: [
                          BoxShadow(
                            color: brand.gradient.last.withValues(alpha: 0.35),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: FilledButton(
                        key: Key('offer-${o.id}'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          foregroundColor: brand.onBrand,
                          padding: const EdgeInsets.symmetric(vertical: 18),
                        ),
                        onPressed: _busy ? null : () => _buy(o),
                        child: Text(_label(o)),
                      ),
                    )
                  : FilledButton.tonal(
                      key: Key('offer-${o.id}'),
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                      onPressed: _busy ? null : () => _buy(o),
                      child: Text(_label(o)),
                    ),
            ),
          TextButton(
            key: const Key('paywall-restore'),
            onPressed: _busy ? null : _restore,
            child: const Text('Restore purchase'),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (best != null) ...[
            const SizedBox(height: 12),
            Text(
              // What Apple (guideline 3.1.2) and Google ask a subscription
              // screen to say before the person buys.
              'New subscribers get a 7-day free trial. After it, ${best.price ?? best.priceLabel} a year is '
              'charged to your $account. The subscription renews every year unless you cancel at least '
              '24 hours before the end of the trial or the current year. Cancel any time in your $account '
              'subscription settings; deleting the app does not cancel it.',
              key: const Key('paywall-terms'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  key: const Key('paywall-terms-link'),
                  onPressed: () => ref.read(linkOpenerProvider).open(termsOfUseUrl),
                  child: const Text('Terms of Use'),
                ),
                TextButton(
                  key: const Key('paywall-privacy-link'),
                  onPressed: () => ref.read(linkOpenerProvider).open(Uri.parse(config.privacyPolicyUrl)),
                  child: const Text('Privacy Policy'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(child: Text(config.privacyNote, style: theme.textTheme.bodySmall)),
            ],
          ),
        ],
      ),
    );
  }

  String _label(ProOffer o) =>
      o.freeTrialDays != null ? 'Start ${o.freeTrialDays}-day free trial' : 'Subscribe  ·  ${o.priceLabel}';
}
