import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/order_alert_sound.dart';
import '../models/order_models.dart';
import 'order_alerts_controller.dart';

final orderAlertCoordinatorProvider = Provider<OrderAlertCoordinator>((ref) {
  final coordinator = OrderAlertCoordinator(ref.read(orderAlertSoundProvider));
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

class _AlertBudget {
  DateTime? deadline;
  bool muted = false;
  bool resolved = false;
  bool played = false;
  bool repeating = false;
  bool soundUnavailable = false;
}

class _AcceptedCue {
  _AcceptedCue(this.due, this.deadline);
  DateTime due;
  final DateTime deadline;
  int attempts = 0;
  bool complete = false;
  Future<bool?> Function(String)? manualVerify;
}

/// One shared foreground player. Accepted orders use a separate queue from
/// the pinned decision sheet so staff actions cannot strand their sound.
/// Budgets survive presentation rebuilds and lifecycle transitions.
class OrderAlertCoordinator {
  OrderAlertCoordinator(this.sound, {DateTime Function()? now})
    : _now = now ?? _monotonicClock();

  static DateTime Function() _monotonicClock() {
    final origin = DateTime.now();
    final elapsed = Stopwatch()..start();
    return () {
      final monotonic = origin.add(elapsed.elapsed);
      final wall = DateTime.now();
      // Include device sleep, without extending a budget if wall time moves back.
      return wall.isAfter(monotonic) ? wall : monotonic;
    };
  }

  static const cadence = Duration(seconds: 4);
  static const budget = Duration(minutes: 2);
  static const queuePause = Duration(seconds: 2);
  static const _singlePulseGap = Duration(seconds: 1);
  // The packaged ringtone is 7.2 s. Leave headroom for native startup.
  static const _acceptedPlayback = Duration(seconds: 8);
  static const _maxAcceptedAttempts = 3;
  final OrderAlertSound sound;
  final DateTime Function() _now;
  final Map<(String, String), _AlertBudget> _budgets = {};
  (String, String)? _current;
  Timer? _timer;
  int _generation = 0;
  bool _foreground = true;
  bool _verified = false;
  bool _disposed = false;
  bool _playInFlight = false;
  bool _testInFlight = false;
  bool _acceptedInFlight = false;
  bool _acceptedPlaying = false;
  int _scope = 0;
  int _lifecycle = 0;
  Timer? _acceptedTimer;
  DateTime? _playerFreeAt;
  DateTime? _protectedUntil;
  Future<bool?> Function(String)? _verifyAccepted;
  final _accepted = <String, _AcceptedCue>{};
  Set<String> _activeAccepted = {};
  final _consumedAccepted = <String>{};
  final soundIssue = ValueNotifier<String?>(null);
  bool _confirmation = false;
  DateTime? _nextPulse;
  DateTime? _nextOrderAt;
  void Function()? _nextOrder;

  int get generation => _generation;
  String? get orderId => _current?.$2;
  String? get locationId => _current?.$1;
  bool get hasTimer => _timer?.isActive ?? false;
  _AlertBudget? get _entry => _budgets[_current];

  void present(String location, String order) {
    if (_disposed || _current == (location, order)) return;
    dismiss();
    _current = (location, order);
    _budgets.putIfAbsent(_current!, _AlertBudget.new);
  }

  /// Call only with a successful canonical detail, obtained in this generation.
  void verify(int token, {required bool needsDecision, required bool paid}) {
    if (_disposed || token != _generation || !_foreground) return;
    final entry = _entry;
    if (entry == null || entry.resolved) return;
    _verified = true;
    if (!paid || (entry.repeating && !needsDecision)) {
      resolve();
      return;
    }
    entry.repeating = needsDecision;
    if (!needsDecision &&
        (_activeAccepted.contains(orderId) ||
            _accepted.containsKey(orderId) ||
            _consumedAccepted.contains(orderId))) {
      return;
    }
    if (entry.muted || _confirmation) return;
    if (entry.played && !entry.repeating) return;
    entry.deadline ??= _now().add(budget);
    _arm();
  }

  void reconcile(String location, List<OrderSummary> orders) {
    if (_current == null || locationId != location) return;
    final order = orders.where((o) => o.id == orderId).firstOrNull;
    if (order == null ||
        !order.paymentStatus.isPaid ||
        (order.status != OrderStatus.pending &&
            (_entry?.repeating == true || !isAcceptedStatus(order.status)))) {
      resolve();
    }
  }

  static bool isAcceptedStatus(OrderStatus status) => const {
    OrderStatus.confirmed,
    OrderStatus.preparing,
    OrderStatus.ready,
  }.contains(status);

  /// Verification returns null for an unavailable detail and false for a
  /// canonical order which is no longer eligible.
  void updateAccepted(List<String> ids, Future<bool?> Function(String) verify) {
    if (_disposed || !_foreground) return;
    _verifyAccepted = verify;
    _activeAccepted = ids.toSet();
    _accepted.removeWhere(
      (id, cue) => !_activeAccepted.contains(id) && cue.manualVerify == null,
    );
    for (final id in ids) {
      if (_consumedAccepted.contains(id)) continue;
      _accepted.putIfAbsent(id, () => _AcceptedCue(_now(), _now().add(budget)));
    }
    _armAccepted();
  }

  void enqueueManualAcceptance(
    String id,
    Future<bool?> Function(String) verify,
  ) {
    if (_disposed || !_foreground || _consumedAccepted.contains(id)) return;
    final cue = _accepted.putIfAbsent(
      id,
      () => _AcceptedCue(_now(), _now().add(budget)),
    );
    cue.manualVerify = verify;
    _armAccepted();
  }

  void _armAccepted() {
    if (!_foreground ||
        _disposed ||
        _acceptedInFlight ||
        _playInFlight ||
        _testInFlight) {
      return;
    }
    _acceptedTimer?.cancel();
    _acceptedTimer = null;
    final now = _now();
    final pending = _accepted.entries
        .where(
          (entry) =>
              !entry.value.complete &&
              now.isBefore(entry.value.deadline) &&
              (entry.value.manualVerify != null || _verifyAccepted != null),
        )
        .toList();
    if (pending.isEmpty) return;
    pending.sort((a, b) => a.value.due.compareTo(b.value.due));
    final next = pending.first;
    var target = next.value.due;
    final freeAt = _playerFreeAt;
    if (freeAt != null && freeAt.isAfter(target)) target = freeAt;
    final delay = target.difference(now);
    _acceptedTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _acceptedTimer = null;
      unawaited(_playAccepted(next.key, next.value));
    });
  }

  Future<void> _playAccepted(String id, _AcceptedCue cue) async {
    if (_disposed ||
        !_foreground ||
        _acceptedInFlight ||
        _playInFlight ||
        _testInFlight ||
        !identical(_accepted[id], cue)) {
      return;
    }
    if (!_now().isBefore(cue.deadline)) {
      _armAccepted();
      return;
    }
    final scope = _scope;
    final lifecycle = _lifecycle;
    bool current() =>
        !_disposed &&
        _foreground &&
        scope == _scope &&
        lifecycle == _lifecycle &&
        identical(_accepted[id], cue);
    _acceptedInFlight = true;
    try {
      bool? verified;
      try {
        final verify = cue.manualVerify ?? _verifyAccepted;
        verified = verify == null ? null : await verify(id);
      } on Object {
        verified = null;
      }
      if (!current()) return;
      if (verified != true) {
        cue.complete = verified == false;
        cue.due = _now().add(cadence);
        return;
      }
      final freeAt = _playerFreeAt;
      if (_playInFlight ||
          _testInFlight ||
          (freeAt != null && freeAt.isAfter(_now()))) {
        cue.due = freeAt ?? _now().add(_singlePulseGap);
        return;
      }
      cue.attempts++;
      _acceptedPlaying = true;
      OrderSoundResult result;
      try {
        result = await sound.play(accepted: true);
      } on Object {
        result = OrderSoundResult.unavailable;
      }
      // A started pulse remains consumed even if iOS paused while replying.
      if (scope != _scope || _disposed) return;
      final started = result.status == OrderSoundStatus.started;
      final devicePolicy = result.reason == 'devicePolicy';
      if (started || devicePolicy || result.reason == 'timeout') {
        _consumedAccepted.add(id);
      }
      cue.complete =
          started ||
          devicePolicy ||
          !result.retryable ||
          cue.attempts >= _maxAcceptedAttempts;
      cue.due = _now().add(cadence);
      if (!current()) return;
      if (started || result.reason == 'timeout') {
        _playerFreeAt = _protectedUntil = _now().add(_acceptedPlayback);
      } else {
        _playerFreeAt = _protectedUntil = _now().add(_singlePulseGap);
      }
      if (started) {
        soundIssue.value = null;
      } else if (result.status == OrderSoundStatus.failed) {
        soundIssue.value = result.reason ?? 'unavailable';
      }
    } finally {
      _acceptedInFlight = false;
      _acceptedPlaying = false;
      _armAccepted();
      _arm();
    }
  }

  void mute() {
    if (_entry == null) return;
    _entry?.muted = true;
    _cancel();
  }

  void beginConfirmation() {
    if (_entry == null) return;
    _confirmation = true;
    _cancel();
  }

  void endConfirmation({required bool confirmed}) {
    if (_entry == null) return;
    _confirmation = false;
    if (confirmed) {
      mute();
    } else {
      _nextPulse = _now().add(queuePause);
      _arm();
    }
  }

  void resolve() {
    if (_entry == null) return;
    _entry?.resolved = true;
    _cancel();
  }

  void suspend() {
    _foreground = false;
    _lifecycle++;
    _acceptedTimer?.cancel();
    _acceptedTimer = null;
    _verifyAccepted = null;
    _accepted.removeWhere((_, cue) => cue.manualVerify != null);
    _playerFreeAt = _protectedUntil = null;
    _verified = false;
    _cancel();
  }

  void resume() {
    if (_disposed) return;
    _foreground = true;
    // Current order needs a fresh canonical verification before any pulse.
    _verified = false;
    _armNextOrder();
  }

  void advance(void Function() next) {
    dismiss();
    _nextOrder = next;
    _nextOrderAt = _now().add(queuePause);
    _armNextOrder();
  }

  void _armNextOrder() {
    if (!_foreground || _disposed || _nextOrder == null) return;
    _timer?.cancel();
    final token = _generation;
    final delay = _nextOrderAt!.difference(_now());
    _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _timer = null;
      if (token != _generation || !_foreground || _disposed) return;
      final next = _nextOrder;
      _nextOrder = null;
      _nextOrderAt = null;
      next?.call();
    });
  }

  void dismiss() {
    _cancel();
    _current = null;
    _verified = false;
    _confirmation = false;
    _nextPulse = null;
    _nextOrder = null;
    _nextOrderAt = null;
  }

  void logout() {
    dismiss();
    _scope++;
    _acceptedTimer?.cancel();
    _acceptedTimer = null;
    _verifyAccepted = null;
    _accepted.clear();
    _consumedAccepted.clear();
    _activeAccepted.clear();
    _playerFreeAt = _protectedUntil = null;
    unawaited(_stop());
    _budgets.clear();
    soundIssue.value = null;
  }

  Future<OrderSoundResult> testSound() async {
    if (!_foreground || _disposed) return OrderSoundResult.inactive;
    if (_current != null ||
        _nextOrder != null ||
        _playInFlight ||
        _testInFlight ||
        _acceptedInFlight ||
        _acceptedTimer?.isActive == true ||
        (_playerFreeAt?.isAfter(_now()) ?? false)) {
      return OrderSoundResult.busy;
    }
    _testInFlight = true;
    try {
      final result = await sound.play(test: true);
      if (result.status == OrderSoundStatus.started &&
          !_disposed &&
          _foreground) {
        _playerFreeAt = _protectedUntil = _now().add(_singlePulseGap);
      }
      return result;
    } on Object {
      return OrderSoundResult.unavailable;
    } finally {
      _testInFlight = false;
      _armAccepted();
      _arm();
    }
  }

  bool get _canPlay {
    final entry = _entry;
    return !_disposed &&
        _foreground &&
        _verified &&
        !_confirmation &&
        entry != null &&
        !entry.muted &&
        !entry.soundUnavailable &&
        !entry.resolved &&
        entry.deadline != null &&
        _now().isBefore(entry.deadline!) &&
        (!entry.played || entry.repeating);
  }

  void _arm() {
    if (!_canPlay ||
        hasTimer ||
        _playInFlight ||
        _acceptedPlaying ||
        _testInFlight) {
      return;
    }
    final deadline = _entry!.deadline!;
    var due = _nextPulse ?? _now();
    final freeAt = _playerFreeAt;
    if (freeAt != null && freeAt.isAfter(due)) due = freeAt;
    final target = due.isBefore(deadline) ? due : deadline;
    final delay = target.difference(_now());
    final token = _generation;
    _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _timer = null;
      if (token != _generation || _disposed) return;
      if (!_canPlay) {
        _cancel();
        return;
      }
      unawaited(_pulse(token));
    });
  }

  Future<void> _pulse(int token) async {
    if (!_canPlay ||
        token != _generation ||
        _playInFlight ||
        _acceptedPlaying ||
        _testInFlight) {
      return;
    }
    if (_playerFreeAt?.isAfter(_now()) ?? false) {
      _arm();
      return;
    }
    _playInFlight = true;
    final entry = _entry!;
    _nextPulse = _now().add(cadence);
    _playerFreeAt = _now().add(entry.repeating ? queuePause : _singlePulseGap);
    OrderSoundResult result;
    try {
      result = await sound.play(soundCount: entry.repeating ? 3 : 1);
    } on Object {
      result = OrderSoundResult.unavailable;
    } finally {
      _playInFlight = false;
    }
    _armAccepted();
    if (_disposed || token != _generation) {
      // stop was already dispatched synchronously by the invalidating action.
      // Do not let a late completion recreate an old timer.
      _arm();
      return;
    }
    if (result.status == OrderSoundStatus.started ||
        result.reason == 'devicePolicy') {
      entry.played = true;
      if (result.status == OrderSoundStatus.started) soundIssue.value = null;
    } else if (result.status == OrderSoundStatus.failed) {
      final reason = result.reason ?? 'unavailable';
      if (soundIssue.value != reason) soundIssue.value = reason;
      entry.soundUnavailable = !result.retryable;
    }
    _arm();
  }

  void _cancel() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    if (!_foreground ||
        !_acceptedPlaying &&
            !_testInFlight &&
            !(_protectedUntil?.isAfter(_now()) ?? false)) {
      _playerFreeAt = null;
      unawaited(_stop());
    }
  }

  Future<void> _stop() async {
    try {
      await sound.stop();
    } on Object {
      // Native lifecycle cleanup is an additional defensive stop.
    }
  }

  void dispose() {
    if (_disposed) return;
    logout();
    _disposed = true;
    _budgets.clear();
    soundIssue.dispose();
  }
}
