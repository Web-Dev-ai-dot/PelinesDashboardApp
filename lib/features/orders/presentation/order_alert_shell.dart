import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/l10n/admin_localizations.dart';
import '../../../core/api/api_exception.dart';

import 'new_order_alert.dart';
import '../../auth/models/admin_session.dart';
import '../../auth/providers/auth_providers.dart';
import '../../locations/models/location.dart';
import '../../locations/providers/locations_providers.dart';
import '../providers/order_alerts_controller.dart';
import '../providers/order_alert_coordinator.dart';
import '../providers/orders_providers.dart';

class OrderAlertShell extends ConsumerStatefulWidget {
  const OrderAlertShell({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<OrderAlertShell> createState() => _OrderAlertShellState();
}

class _OrderAlertShellState extends ConsumerState<OrderAlertShell>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _snapshot = 0;
  bool _isResumed = true;
  bool _sessionEnded = false;
  RawDialogRoute<void>? _alertRoute;
  NavigatorState? _alertNavigator;
  String? _alertLocation;
  late final FullscreenAlertVisibility _visibility;
  late final OrderAlertCoordinator _feedback;

  @override
  void initState() {
    super.initState();
    _visibility = ref.read(fullscreenOrderAlertVisibleProvider.notifier);
    _feedback = ref.read(orderAlertCoordinatorProvider);
    WidgetsBinding.instance.addObserver(this);
    _isResumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (_isResumed) {
      _feedback.resume();
      _startPolling();
    }
    if (!_isResumed) _feedback.suspend();
    ref.listenManual<ManualAcceptance?>(manualAcceptanceProvider, (_, event) {
      if (event == null || !_isCurrentScope(event.locationId, event.account)) {
        return;
      }
      _feedback.enqueueManualAcceptance(
        event.orderId,
        (id) => _verifyAccepted(id, event.locationId, event.account),
      );
    });
    // Seed from an already-loaded snapshot as well as subsequent polling.
    ref.listenManual<AsyncValue<TodayOrdersState>>(
      todayOrdersProvider,
      (_, next) => _processSnapshot(next),
      fireImmediately: true,
    );
    ref.listenManual<AsyncValue<Location?>>(currentLocationProvider, (
      previous,
      next,
    ) {
      if (previous?.value?.id != next.value?.id) {
        _snapshot++;
        _feedback.logout();
        ref
            .read(orderAlertsProvider.notifier)
            .invalidatePendingSnapshots(resetScope: true);
      }
      _processSnapshot(ref.read(todayOrdersProvider));
    }, fireImmediately: true);
  }

  void _processSnapshot(AsyncValue<TodayOrdersState> next) {
    if (!mounted || _sessionEnded || !_isResumed) return;
    final Location? selected = ref.read(currentLocationProvider).value;
    final TodayOrdersState? snapshot = next.value;
    if (selected == null ||
        snapshot == null ||
        next.isLoading ||
        next.hasError ||
        snapshot.snapshotLocationId != selected.id ||
        snapshot.fullLocationSnapshot == null ||
        snapshot.isRefreshing ||
        snapshot.refreshError != null) {
      return;
    }
    _feedback.reconcile(selected.id, snapshot.fullLocationSnapshot!);
    final account = ref.read(authControllerProvider).value?.profile.id;
    final serial = ++_snapshot;
    unawaited(_queueAccepted(selected.id, account, serial, snapshot));
  }

  Future<void> _queueAccepted(
    String location,
    String? account,
    int serial,
    TodayOrdersState snapshot,
  ) async {
    final alerts = ref.read(orderAlertsProvider.notifier);
    await alerts.processSnapshot(
      locationId: location,
      orders: snapshot.fullLocationSnapshot!,
      mayPlaySound: true,
      accountId: account,
      snapshotAt: snapshot.refreshedAt,
    );
    if (!_isCurrentScope(location, account) || serial != _snapshot) return;
    final state = ref.read(orderAlertsProvider).value;
    if (state?.locationId != location) return;
    _feedback.updateAccepted(
      state!.acceptedIds,
      (id) => _verifyAccepted(id, location, account),
    );
  }

  bool _isCurrentScope(String location, String? account) =>
      mounted &&
      !_sessionEnded &&
      _isResumed &&
      ref.read(currentLocationProvider).value?.id == location &&
      ref.read(authControllerProvider).value?.profile.id == account;

  Future<bool?> _verifyAccepted(
    String id,
    String location,
    String? account,
  ) async {
    if (!_isCurrentScope(location, account)) return null;
    try {
      final order = await ref.read(ordersRepositoryProvider).getOrderById(id);
      if (!_isCurrentScope(location, account)) return null;
      return order.id == id &&
          order.locationId == location &&
          order.paymentStatus.isPaid &&
          OrderAlertCoordinator.isAcceptedStatus(order.status);
    } on ApiException catch (error) {
      return error.statusCode == 404 ? false : null;
    }
  }

  @override
  void dispose() {
    _feedback.logout();
    _timer?.cancel();
    final route = _alertRoute;
    final navigator = _alertNavigator;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route?.isActive == true && navigator?.mounted == true) {
        navigator!.removeRoute(route!);
      }
      _visibility.setVisible(false);
    });
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isResumed = state == AppLifecycleState.resumed;
    if (_isResumed) {
      _feedback.resume();
      _startPolling();
      ref.read(appResumeTickProvider.notifier).resumed();
      unawaited(ref.read(todayOrdersProvider.notifier).refresh());
    } else {
      _snapshot++;
      _feedback.suspend();
      _timer?.cancel();
      _timer = null;
    }
  }

  void _startPolling() {
    _timer?.cancel();
    if (_sessionEnded) return;
    _timer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(ref.read(todayOrdersProvider.notifier).refresh()),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(currentLocationProvider);
    ref.watch(todayOrdersProvider);
    ref.watch(orderAlertsProvider);

    ref.listen<AsyncValue<AdminSession?>>(authControllerProvider, (
      previous,
      next,
    ) {
      final previousAccount = previous?.value?.profile.id;
      final nextAccount = next.value?.profile.id;
      if (previousAccount != nextAccount &&
          (previousAccount != null || nextAccount != null)) {
        _snapshot++;
        _sessionEnded = nextAccount == null;
        _timer?.cancel();
        _timer = null;
        _feedback.logout();
        ref.read(orderAlertsProvider.notifier).clearMemory();
        if (_alertRoute != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _closeAlert();
          });
        }
        if (!_sessionEnded && _isResumed) {
          _feedback.resume();
          _startPolling();
        }
      } else if (_sessionEnded && next.value != null) {
        _sessionEnded = false;
        if (_isResumed) {
          _feedback.resume();
          _startPolling();
        }
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _syncAlert());
    return ValueListenableBuilder<String?>(
      valueListenable: _feedback.soundIssue,
      builder: (context, issue, child) => issue == null
          ? child!
          : Column(
              children: [
                Material(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          tr(
                            context,
                            'Order sound could not start. Try Test sound in My Profile.',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(child: child!),
              ],
            ),
      child: widget.child,
    );
  }

  void _syncAlert() {
    if (!mounted) return;
    final location = ref.read(currentLocationProvider).value;
    final alerts = ref.read(orderAlertsProvider).value;
    if (_alertRoute != null) {
      if (location?.id != _alertLocation ||
          alerts?.locationId != _alertLocation) {
        _closeAlert();
      }
      return;
    }
    if (_sessionEnded ||
        !_isResumed ||
        location == null ||
        alerts?.locationId != location.id ||
        alerts!.unseenIds.isEmpty) {
      return;
    }
    final container = ProviderScope.containerOf(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = RawDialogRoute<void>(
      barrierDismissible: false,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 250),
      transitionBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
      pageBuilder: (sheetContext, _, _) => UncontrolledProviderScope(
        container: container,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
            ),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: FractionallySizedBox(
                heightFactor: .9,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: NewOrderAlertQueue(
                      location: location,
                      onEmpty: _closeAlert,
                      onViewOrder: (id) {
                        if (!mounted ||
                            _sessionEnded ||
                            ref.read(currentLocationProvider).value?.id !=
                                location.id) {
                          return;
                        }
                        final router = GoRouter.maybeOf(context);
                        if (router != null) {
                          unawaited(
                            router.push(
                              '/app/orders/${Uri.encodeComponent(id)}',
                            ),
                          );
                        }
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _alertRoute = route;
    _alertLocation = location.id;
    _alertNavigator = navigator;
    _visibility.setVisible(true);
    unawaited(
      navigator.push(route).whenComplete(() {
        if (_alertRoute == route) {
          _feedback.dismiss();
          _alertRoute = null;
          _alertLocation = null;
          _visibility.setVisible(false);
        }
      }),
    );
  }

  void _closeAlert() {
    _feedback.dismiss();
    final route = _alertRoute;
    _alertRoute = null;
    _alertLocation = null;
    _visibility.setVisible(false);
    if (route?.isActive == true && _alertNavigator?.mounted == true) {
      _alertNavigator!.removeRoute(route!);
    }
  }
}
