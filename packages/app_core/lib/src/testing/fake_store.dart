import 'dart:async';

import '../entitlements/store.dart';

/// A store you drive from an E2E test: it answers like App Store or Play
/// would, including the slow, pending and broken cases.
class FakeStoreGateway implements StoreGateway {
  FakeStoreGateway({this.price = r'$9.99', this.freeTrialDays = 7});

  String price;
  int? freeTrialDays;
  bool available = true;
  bool hasProduct = true;

  /// What the next buy does.
  StoreEventStatus nextBuy = StoreEventStatus.purchased;

  /// Whether the person has an active subscription the store would restore.
  bool subscribed = false;

  /// When true, restore throws, like a store that cannot be reached.
  bool restoreFails = false;
  final completed = <StoreEvent>[];
  int buys = 0;
  final _events = StreamController<List<StoreEvent>>.broadcast();

  @override
  Stream<List<StoreEvent>> get events => _events.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<List<StoreProduct>> products(Set<String> ids) async => [
    if (hasProduct && ids.contains(proProductId))
      StoreProduct(id: proProductId, price: price, freeTrialDays: freeTrialDays),
  ];

  @override
  Future<void> buy(StoreProduct product) async {
    buys++;
    final status = nextBuy;
    if (status == StoreEventStatus.purchased) subscribed = true;
    scheduleMicrotask(() => _events.add([
      StoreEvent(
        productId: product.id,
        status: status,
        needsCompletion: status == StoreEventStatus.purchased || status == StoreEventStatus.error,
      ),
    ]));
  }

  /// Finishes a pending purchase, as when a parent approves Ask to Buy or a
  /// cash payment clears on Play. Arrives even with the paywall closed.
  void approvePending() {
    subscribed = true;
    _events.add([const StoreEvent(productId: proProductId, status: StoreEventStatus.purchased, needsCompletion: true)]);
  }

  /// The subscription ran out, was cancelled at the end of the trial, or was
  /// refunded: the store simply stops reporting it.
  void expire() => subscribed = false;

  @override
  Future<void> restore() async {
    if (restoreFails) throw StateError('store unreachable');
    if (subscribed) {
      scheduleMicrotask(() => _events.add([
        const StoreEvent(productId: proProductId, status: StoreEventStatus.restored, needsCompletion: true),
      ]));
    }
  }

  @override
  Future<void> complete(StoreEvent event) async => completed.add(event);
}
