import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'entitlements.dart';

/// The one Pro product, the same id in App Store Connect and Play Console:
/// a yearly auto-renewing subscription with a 7-day free trial.
const proProductId = 'pro_annual';

/// A product as the store reports it, with the price already localised.
class StoreProduct {
  const StoreProduct({required this.id, required this.price, this.freeTrialDays, this.raw});
  final String id;

  /// Localised price for one year, exactly as the store formats it.
  final String price;

  /// Length of the free trial the store will give this person, if any.
  final int? freeTrialDays;

  /// The platform object, for the real gateway's own use.
  final Object? raw;
}

enum StoreEventStatus { purchased, restored, pending, error, cancelled }

/// One update from the store about a purchase.
class StoreEvent {
  const StoreEvent({required this.productId, required this.status, this.needsCompletion = false, this.raw});
  final String productId;
  final StoreEventStatus status;

  /// The store wants this purchase finished (Play refunds a purchase that is
  /// never acknowledged; StoreKit keeps re-sending an unfinished one).
  final bool needsCompletion;
  final Object? raw;
}

/// What the app needs from App Store / Play billing. The real one wraps the
/// in_app_purchase plugin ([IapStoreGateway]); tests use [FakeStoreGateway].
abstract class StoreGateway {
  Future<bool> isAvailable();
  Future<List<StoreProduct>> products(Set<String> ids);
  Future<void> buy(StoreProduct product);

  /// Asks the store to re-send every purchase that is active right now. Both
  /// stores send only active ones: StoreKit 2 walks currentEntitlements and
  /// Play's queryPurchases leaves out expired and refunded subscriptions.
  Future<void> restore();
  Stream<List<StoreEvent>> get events;
  Future<void> complete(StoreEvent event);
}

/// Pro, sold through the store.
///
/// - Listens to the store from app start, so a purchase that finishes while
///   the paywall is closed (or after the app was killed mid-purchase) still
///   turns Pro on, and every purchase is completed so Play keeps it.
/// - On start and on [refresh] asks the store for active purchases. Pro turns
///   off only when the store answered and had none: an expired, cancelled or
///   refunded subscription. Offline or a store error keeps the last answer,
///   so nobody loses Pro on a plane.
class StoreEntitlementService implements EntitlementService {
  StoreEntitlementService(this._store, this._prefs, {this.restoreWindow = const Duration(seconds: 2)}) {
    _sub = _store.events.listen(_onEvents);
  }

  static const _key = 'core.pro.active';
  static const _checkedKey = 'core.pro.checkedAt';

  final StoreGateway _store;
  final SharedPreferences _prefs;

  /// How long to wait for restored purchases before deciding there are none.
  final Duration restoreWindow;
  late final StreamSubscription<List<StoreEvent>> _sub;
  final _controller = StreamController<bool>.broadcast();
  Completer<PurchaseOutcome>? _buying;
  Completer<void>? _restoring;
  bool _sawActive = false;
  List<StoreProduct>? _products;

  @override
  bool get isPro => _prefs.getBool(_key) ?? false;

  /// When the store last answered a check, or null if it never has.
  DateTime? get lastChecked {
    final ms = _prefs.getInt(_checkedKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  @override
  bool get proIsFreeForNow => false;

  @override
  Stream<bool> watchIsPro() async* {
    yield isPro;
    yield* _controller.stream;
  }

  Future<void> _set(bool value) async {
    final changed = value != isPro;
    await _prefs.setBool(_key, value);
    if (changed) _controller.add(value);
  }

  Future<void> _onEvents(List<StoreEvent> events) async {
    for (final e in events) {
      if (e.productId != proProductId) {
        if (e.needsCompletion) await _store.complete(e);
        continue;
      }
      switch (e.status) {
        case StoreEventStatus.purchased:
        case StoreEventStatus.restored:
          _sawActive = true;
          await _set(true);
          _finishBuy(PurchaseOutcome.purchased);
        case StoreEventStatus.pending:
          _finishBuy(PurchaseOutcome.pending);
        case StoreEventStatus.cancelled:
          _finishBuy(PurchaseOutcome.cancelled);
        case StoreEventStatus.error:
          _finishBuy(PurchaseOutcome.failed);
      }
      if (e.needsCompletion) await _store.complete(e);
    }
  }

  void _finishBuy(PurchaseOutcome outcome) {
    final c = _buying;
    if (c != null && !c.isCompleted) c.complete(outcome);
  }

  @override
  Future<List<ProOffer>> offers() async {
    try {
      if (!await _store.isAvailable()) return const [];
      final found = await _store.products({proProductId});
      _products = found;
      return [
        for (final p in found.where((p) => p.id == proProductId))
          ProOffer(
            id: p.id,
            title: 'Pro yearly',
            priceLabel: '${p.price} / year',
            price: p.price,
            freeTrialDays: p.freeTrialDays,
            note: p.freeTrialDays == null ? null : '${p.freeTrialDays}-day free trial',
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<PurchaseOutcome> purchase(ProOffer offer) async {
    if (_buying != null && !_buying!.isCompleted) return _buying!.future;
    final product = (_products ?? const []).where((p) => p.id == offer.id).firstOrNull;
    if (product == null) return PurchaseOutcome.unavailable;
    final c = _buying = Completer<PurchaseOutcome>();
    try {
      await _store.buy(product);
    } catch (_) {
      _finishBuy(PurchaseOutcome.failed);
    }
    return c.future;
  }

  @override
  Future<bool> restore() async {
    await refresh();
    return isPro;
  }

  /// Asks the store what is active now. See the class comment for when Pro
  /// turns off.
  Future<void> refresh() async {
    if (_restoring != null) return _restoring!.future;
    final done = _restoring = Completer<void>();
    try {
      if (!await _store.isAvailable()) return;
      _sawActive = false;
      await _store.restore();
      // Restored purchases arrive on the event stream; give them a moment.
      final until = DateTime.now().add(restoreWindow);
      while (!_sawActive && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!_sawActive) await _set(false);
      await _prefs.setInt(_checkedKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      // The store could not answer: keep the last known state.
    } finally {
      done.complete();
      _restoring = null;
    }
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await _controller.close();
  }
}
