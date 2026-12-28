import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/settings.dart';
import 'iap_gateway.dart';
import 'store.dart';

class ProOffer {
  const ProOffer({required this.id, required this.title, required this.priceLabel, this.note, this.price, this.freeTrialDays});
  final String id;
  final String title;
  final String priceLabel;
  final String? note;

  /// The yearly price alone, as the store formats it.
  final String? price;
  final int? freeTrialDays;
}

/// pending: the store took the order but is waiting on someone else, such as
/// a parent approving Ask to Buy or a cash payment clearing on Play.
enum PurchaseOutcome { purchased, cancelled, failed, unavailable, pending }

/// What the app knows about the paid tier. Shipped builds use
/// [StoreEntitlementService] (store.dart) over the App Store and Play.
abstract class EntitlementService {
  bool get isPro;
  Stream<bool> watchIsPro();
  Future<List<ProOffer>> offers();
  Future<PurchaseOutcome> purchase(ProOffer offer);
  Future<bool> restore();

  /// True while every Pro feature is given away because store billing is not
  /// set up yet. Screens use it to say "free for now" instead of thanking the
  /// person for a purchase they never made.
  bool get proIsFreeForNow => false;
}

/// A local stand-in for tests that only need Pro on or off: a purchase flips
/// a stored flag when [allowDebugPurchase] is true.
class LocalEntitlementService implements EntitlementService {
  LocalEntitlementService(this._prefs, {required this.allowDebugPurchase});

  static const _key = 'core.debugPro';
  final SharedPreferences _prefs;
  final bool allowDebugPurchase;
  final _controller = StreamController<bool>.broadcast();

  @override
  bool get isPro => _prefs.getBool(_key) ?? false;

  @override
  Stream<bool> watchIsPro() async* {
    yield isPro;
    yield* _controller.stream;
  }

  @override
  Future<List<ProOffer>> offers() async => const [
    ProOffer(id: 'pro_annual', title: 'Pro yearly', priceLabel: '\$9.99 / year', note: '7-day free trial', price: '\$9.99', freeTrialDays: 7),
  ];

  @override
  Future<PurchaseOutcome> purchase(ProOffer offer) async {
    if (!allowDebugPurchase) return PurchaseOutcome.unavailable;
    await setPro(true);
    return PurchaseOutcome.purchased;
  }

  @override
  Future<bool> restore() async => isPro;

  @override
  bool get proIsFreeForNow => false;

  Future<void> setPro(bool value) async {
    await _prefs.setBool(_key, value);
    _controller.add(value);
  }
}

/// Pro used to be free for everyone before store billing existed (builds up
/// to 0.1.0). Kept for tests that want every feature on with nothing to buy.
class FreeForNowEntitlementService implements EntitlementService {
  const FreeForNowEntitlementService();
  @override
  bool get isPro => true;
  @override
  Stream<bool> watchIsPro() => Stream.value(true);
  @override
  Future<List<ProOffer>> offers() async => const [];
  @override
  Future<PurchaseOutcome> purchase(ProOffer offer) async => PurchaseOutcome.unavailable;
  @override
  Future<bool> restore() async => true;
  @override
  bool get proIsFreeForNow => true;
}

/// The store the shipped app sells Pro through. Tests override this with a
/// [FakeStoreGateway].
final storeGatewayProvider = Provider<StoreGateway>(
  (ref) => IapStoreGateway(storeProductId: ref.watch(appConfigProvider).storeProductId),
);

final entitlementServiceProvider = Provider<EntitlementService>((ref) {
  final service = StoreEntitlementService(ref.watch(storeGatewayProvider), ref.watch(sharedPrefsProvider));
  // Ask the store what is active as soon as the app starts.
  unawaited(service.refresh());
  ref.onDispose(service.dispose);
  return service;
});

final isProProvider = StreamProvider<bool>((ref) => ref.watch(entitlementServiceProvider).watchIsPro());

/// Synchronous read for gating decisions. The service's own value comes
/// first: the stream's last value can be stale, because Riverpod pauses a
/// stream whose only listeners sit on a covered screen (the home screen's ad
/// dock while a room screen is open), so a purchase made meanwhile would not
/// have reached it yet.
bool isProNow(WidgetRef ref) =>
    ref.read(entitlementServiceProvider).isPro || (ref.read(isProProvider).value ?? false);
