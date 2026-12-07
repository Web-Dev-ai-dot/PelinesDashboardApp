import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/order_alert_sound.dart';
import '../data/order_alert_store.dart';
import '../models/order_models.dart';

final orderAlertStoreProvider = Provider<OrderAlertStore>((Ref ref) {
  return SharedPreferencesOrderAlertStore();
});

final orderAlertSoundProvider = Provider<OrderAlertSound>((Ref ref) {
  final OrderAlertSound sound = AssetOrderAlertSound();
  ref.onDispose(() => unawaited(sound.dispose()));
  return sound;
});

final orderAlertsProvider =
    AsyncNotifierProvider<OrderAlertsController, OrderAlertsState>(
      OrderAlertsController.new,
    );

final appResumeTickProvider = NotifierProvider<AppResumeTick, int>(
  AppResumeTick.new,
);

class AppResumeTick extends Notifier<int> {
  @override
  int build() => 0;

  void resumed() => state++;
}

class OrderAlertsState {
  const OrderAlertsState({
    this.locationId,
    this.knownIds = const <String>[],
    this.unseenIds = const <String>[],
    this.version = 0,
    this.acceptedIds = const <String>[],
  });

  final String? locationId;
  final List<String> knownIds;
  final List<String> unseenIds;
  final int version;
  final List<String> acceptedIds;

  int get unseenCount => unseenIds.length;
}

class OrderAlertsController extends AsyncNotifier<OrderAlertsState> {
  static const int maxIdsPerLocation = 200;
  Future<void> _serial = Future<void>.value();
  int _epoch = 0;
  String? _storeKey;
  DateTime? _baseline;
  Set<String> _waitingForPayment = {};

  void invalidatePendingSnapshots({bool resetScope = false}) {
    _epoch++;
    if (resetScope) {
      _storeKey = null;
      _baseline = null;
      _waitingForPayment.clear();
    }
  }

  @override
  Future<OrderAlertsState> build() async => const OrderAlertsState();

  Future<void> processSnapshot({
    required String locationId,
    required List<OrderSummary> orders,
    required bool mayPlaySound,
    String? accountId,
    DateTime? snapshotAt,
  }) {
    final epoch = _epoch;
    final key = accountId == null
        ? locationId
        : 'account/$accountId/$locationId';
    final Completer<void> done = Completer<void>();
    _serial = _serial
        .then((_) async {
          if (ref.mounted && epoch == _epoch) {
            await _processSnapshot(locationId, key, orders, epoch, snapshotAt);
          }
          done.complete();
        })
        .catchError((Object error, StackTrace stackTrace) {
          if (!done.isCompleted) done.completeError(error, stackTrace);
        });
    return done.future;
  }

  Future<void> _processSnapshot(
    String locationId,
    String key,
    List<OrderSummary> orders,
    int epoch,
    DateTime? snapshotAt,
  ) async {
    final OrderAlertStore store = ref.read(orderAlertStoreProvider);
    final StoredOrderAlerts? stored = await store.read(key);
    if (!ref.mounted || epoch != _epoch) return;
    final bool sameLocation =
        _storeKey == key && state.value?.locationId == locationId;
    _storeKey = key;
    if (!sameLocation) {
      _baseline = snapshotAt;
      _waitingForPayment = {};
    }
    final accepted = sameLocation
        ? state.value!.acceptedIds.toSet()
        : <String>{};
    final List<String> known = sameLocation
        ? List<String>.of(state.value!.knownIds)
        : List<String>.of(stored?.knownIds ?? const <String>[]);
    final List<String> unseen = sameLocation
        ? List<String>.of(state.value!.unseenIds)
        : List<String>.of(stored?.unseenIds ?? const <String>[]);

    final locationOrders = orders.where(
      (order) => order.locationId == locationId,
    );
    final Set<String> operationalIds = locationOrders
        .where(_isOperational)
        .map((OrderSummary order) => order.id)
        .toSet();
    final baseline = _baseline;
    final eligible = locationOrders.where((order) {
      if (!_isOperational(order)) return false;
      if (order.status == OrderStatus.pending) return true;
      if (baseline == null) return order.status == OrderStatus.confirmed;
      return order.createdAt.isAfter(baseline) ||
          _waitingForPayment.contains(order.id);
    }).toList();
    _waitingForPayment = {
      for (final order in locationOrders)
        if (order.paymentStatus == PaymentStatus.unpaid &&
            order.status == OrderStatus.pending)
          order.id,
    };
    final acceptedActive = locationOrders
        .where(
          (order) =>
              _isOperational(order) && order.status != OrderStatus.pending,
        )
        .map((order) => order.id)
        .toSet();
    accepted.retainAll(acceptedActive);

    final version = sameLocation ? state.value!.version : stored?.version ?? 0;
    final startsScope = !sameLocation && snapshotAt != null;
    if (version < StoredOrderAlerts.fullSnapshotVersion || startsScope) {
      known.addAll(operationalIds);
      // Persisted decisions can resume. Already accepted orders from an old
      // scope must not fall back to the dialog's one-shot sound.
      if (startsScope) unseen.removeWhere(acceptedActive.contains);
    } else {
      final Set<String> knownSet = known.toSet();
      final newOrders = eligible.where((order) => knownSet.add(order.id));
      for (final order in newOrders) {
        known.add(order.id);
        if (!unseen.contains(order.id)) unseen.add(order.id);
        if (order.status != OrderStatus.pending) accepted.add(order.id);
      }
      // Presentation owns audio/haptics. Detection only maintains the queue.
    }

    unseen.removeWhere((String id) => !operationalIds.contains(id));
    final OrderAlertsState next = OrderAlertsState(
      locationId: locationId,
      version: StoredOrderAlerts.fullSnapshotVersion,
      // Keep all currently operational IDs; cap only historical IDs. Otherwise
      // a large active snapshot re-alerts evicted IDs on every poll.
      knownIds: [
        ..._bounded(known.where((id) => !operationalIds.contains(id)).toList()),
        ...{...known, ...unseen}.where(operationalIds.contains),
      ],
      unseenIds: unseen.toSet().toList(),
      acceptedIds: accepted.toList(growable: false),
    );
    state = AsyncData<OrderAlertsState>(next);
    try {
      await store.write(
        key,
        StoredOrderAlerts(
          knownIds: next.knownIds,
          unseenIds: next.unseenIds,
          version: next.version,
        ),
      );
    } on Object {
      // Persistence failure must not break foreground detection or UI.
    }
  }

  Future<void> acknowledge(String orderId) async {
    final OrderAlertsState? current = state.value;
    final String? locationId = current?.locationId;
    final key = _storeKey ?? locationId;
    if (current == null ||
        locationId == null ||
        key == null ||
        !current.unseenIds.contains(orderId)) {
      return;
    }
    // A pending snapshot read must not restore this acknowledgement.
    _epoch++;
    final OrderAlertsState next = OrderAlertsState(
      locationId: locationId,
      knownIds: current.knownIds,
      acceptedIds: current.acceptedIds,
      version: current.version,
      unseenIds: current.unseenIds.where((String id) => id != orderId).toList(),
    );
    state = AsyncData<OrderAlertsState>(next);
    try {
      await ref
          .read(orderAlertStoreProvider)
          .write(
            key,
            StoredOrderAlerts(
              knownIds: next.knownIds,
              unseenIds: next.unseenIds,
              version: next.version,
            ),
          );
    } on Object {
      // Acknowledgement remains effective in memory if persistence fails.
    }
  }

  void clearMemory() {
    invalidatePendingSnapshots(resetScope: true);
    state = const AsyncData<OrderAlertsState>(OrderAlertsState());
  }

  static bool _isOperational(OrderSummary order) =>
      order.paymentStatus.isPaid &&
      const <OrderStatus>{
        OrderStatus.pending,
        OrderStatus.confirmed,
        OrderStatus.preparing,
        OrderStatus.ready,
      }.contains(order.status);

  static List<String> _bounded(List<String> ids) {
    final List<String> unique = <String>[];
    for (final String id in ids.reversed) {
      if (!unique.contains(id)) unique.add(id);
      if (unique.length == maxIdsPerLocation) break;
    }
    return unique.reversed.toList(growable: false);
  }
}
