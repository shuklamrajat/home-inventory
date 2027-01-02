import 'dart:async';

import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'store.dart';

/// App Store and Play billing through the in_app_purchase plugin.
/// On a platform with no store (desktop test runs) every call reports the
/// store as unavailable instead of throwing.
///
/// Apple's product ids are unique across the whole developer account, so
/// each app sells Pro under its own store id ([storeProductId], e.g.
/// wagebird_pro_annual). The rest of the app only ever sees [proProductId]:
/// this class maps one to the other in both directions.
class IapStoreGateway implements StoreGateway {
  IapStoreGateway({InAppPurchase? iap, this.storeProductId = proProductId}) : _given = iap;
  final InAppPurchase? _given;
  final String storeProductId;

  String _toStore(String id) => id == proProductId ? storeProductId : id;
  // Anything but this app's own store id is kept apart from proProductId,
  // even a product that happens to be called pro_annual itself, so only the
  // subscription this app sells can turn Pro on.
  String _fromStore(String id) => id == storeProductId ? proProductId : 'store:$id';

  InAppPurchase? get _iapOrNull {
    if (_given != null) return _given;
    try {
      return InAppPurchase.instance;
    } catch (_) {
      return null;
    }
  }

  InAppPurchase get _iap => _iapOrNull!;

  @override
  Stream<List<StoreEvent>> get events {
    final iap = _iapOrNull;
    if (iap == null) return const Stream.empty();
    try {
      return iap.purchaseStream.map((list) => [for (final p in list) _event(p)]);
    } catch (_) {
      return const Stream.empty();
    }
  }

  StoreEvent _event(PurchaseDetails p) => StoreEvent(
    productId: _fromStore(p.productID),
    status: switch (p.status) {
      PurchaseStatus.purchased => StoreEventStatus.purchased,
      PurchaseStatus.restored => StoreEventStatus.restored,
      PurchaseStatus.pending => StoreEventStatus.pending,
      PurchaseStatus.error => StoreEventStatus.error,
      PurchaseStatus.canceled => StoreEventStatus.cancelled,
    },
    needsCompletion: p.pendingCompletePurchase,
    raw: p,
  );

  @override
  Future<bool> isAvailable() async {
    final iap = _iapOrNull;
    if (iap == null) return false;
    try {
      return await iap.isAvailable();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<StoreProduct>> products(Set<String> ids) async {
    final response = await _iap.queryProductDetails({for (final id in ids) _toStore(id)});
    final byId = <String, List<ProductDetails>>{};
    for (final d in response.productDetails) {
      byId.putIfAbsent(_fromStore(d.id), () => []).add(d);
    }
    return [for (final e in byId.entries) _pick(e.key, e.value)];
  }

  /// Play lists one entry per subscription offer (the plain yearly base plan
  /// and the free-trial offer on it). Buy the trial offer when Play offers it
  /// to this person, and show the yearly price from its recurring phase.
  /// StoreKit lists one product and applies the free trial itself to people
  /// who are eligible, so its trial length is left unknown here.
  StoreProduct _pick(String id, List<ProductDetails> details) {
    final play = details.whereType<GooglePlayProductDetails>().toList();
    if (play.isEmpty) return StoreProduct(id: id, price: details.first.price, raw: details.first);
    GooglePlayProductDetails? trial;
    int? trialDays;
    String? yearly;
    for (final d in play) {
      final i = d.subscriptionIndex;
      final offer = i == null ? null : d.productDetails.subscriptionOfferDetails?[i];
      if (offer == null) continue;
      final phases = offer.pricingPhases;
      yearly ??= phases.last.formattedPrice;
      final free = phases.where((ph) => ph.priceAmountMicros == 0).firstOrNull;
      if (free != null && trial == null) {
        trial = d;
        trialDays = _days(free.billingPeriod);
      }
    }
    final chosen = trial ?? play.first;
    return StoreProduct(id: id, price: yearly ?? chosen.price, freeTrialDays: trialDays, raw: chosen);
  }

  /// ISO 8601 period such as P7D or P1W, in days.
  static int? _days(String period) {
    final m = RegExp(r'^P(?:(\d+)W)?(?:(\d+)D)?$').firstMatch(period);
    if (m == null) return null;
    return int.parse(m[1] ?? '0') * 7 + int.parse(m[2] ?? '0');
  }

  @override
  Future<void> buy(StoreProduct product) async {
    final details = product.raw! as ProductDetails;
    await _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: details));
  }

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Future<void> complete(StoreEvent event) => _iap.completePurchase(event.raw! as PurchaseDetails);
}
