import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/api/api_exception.dart';
import '../../account/data/account_repository.dart';
import '../../account/models/profile.dart';
import '../data/auth_repository.dart';
import '../models/admin_session.dart';
import 'auth_providers.dart';

class AuthController extends AsyncNotifier<AdminSession?> {
  late AuthRepository _auth;
  late AccountRepository _account;
  int _revision = 0;
  bool _signingOut = false;
  bool _sessionEnded = false;
  bool _signingIn = false;
  bool _verifyingSavedSession = false;

  bool get isVerifyingSavedSession => _verifyingSavedSession && !_signingOut;

  @override
  Future<AdminSession?> build() async {
    _auth = ref.watch(authRepositoryProvider);
    _account = ref.watch(accountRepositoryProvider);
    final subscription = _auth.authStateChanges.listen(
      (AuthState event) {
        if (event.event == AuthChangeEvent.signedOut && !_signingOut) {
          _sessionEnded =
              event.signOutReason == SignOutReason.sessionExpired ||
              event.signOutReason == SignOutReason.sessionMissing;
          if (!state.isLoading) {
            state = const AsyncData<AdminSession?>(null);
            if (_sessionEnded) {
              state = AsyncError<AdminSession?>(
                const StoredSessionEndedException(),
                StackTrace.current,
              );
            }
          }
        }
        if (event.event == AuthChangeEvent.signedIn &&
            !_signingIn &&
            !_signingOut &&
            !state.isLoading &&
            event.session?.user.id != state.value?.profile.id &&
            event.session?.user.id == _auth.currentSession?.user.id) {
          unawaited(retrySession());
        }
        if (event.event == AuthChangeEvent.tokenRefreshed &&
            state.hasError &&
            state.error is ApiException &&
            (state.error as ApiException).statusCode != 403) {
          unawaited(retrySession());
        }
      },
      onError: (Object _) {
        // SDK refresh failures also reach the awaiting request.
      },
    );
    ref.onDispose(subscription.cancel);

    _verifyingSavedSession = _auth.hasSession;
    if (!_verifyingSavedSession) return null;
    final revision = _revision;
    try {
      return await _loadAdminProfile();
    } finally {
      if (revision == _revision) _verifyingSavedSession = false;
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    if (state.isLoading || _signingOut || _signingIn) return;
    _signingIn = true;
    _sessionEnded = false;
    final revision = ++_revision;
    state = const AsyncLoading<AdminSession?>();
    try {
      final result = await AsyncValue.guard(() async {
        await _auth.signIn(email: email, password: password);
        if (revision != _revision) {
          if (_auth.hasSession) await _auth.signOut();
          return null;
        }
        return _loadAdminProfile();
      });
      if (ref.mounted && revision == _revision) state = result;
    } finally {
      _signingIn = false;
    }
  }

  Future<void> retrySession() async {
    if (state.isLoading || _signingOut || _signingIn) return;
    final revision = ++_revision;
    _verifyingSavedSession = _auth.hasSession;
    state = const AsyncLoading<AdminSession?>();
    final result = await AsyncValue.guard(() async {
      if (!_auth.hasSession) return null;
      return _loadAdminProfile();
    });
    if (ref.mounted && revision == _revision) {
      _verifyingSavedSession = false;
      state = result;
    }
  }

  Future<void> signOut() async {
    if (_signingOut) return;
    _signingOut = true;
    _verifyingSavedSession = false;
    _sessionEnded = false;
    final revision = ++_revision;
    state = const AsyncLoading<AdminSession?>();
    try {
      final result = await AsyncValue.guard<AdminSession?>(() async {
        await _auth.signOut();
        return null;
      });
      if (ref.mounted && revision == _revision) state = result;
    } finally {
      _signingOut = false;
    }
  }

  void adoptCanonicalProfile(Profile profile) {
    final AdminSession? current = state.asData?.value;
    if (current == null ||
        current.profile.id != profile.id ||
        profile.role != ProfileRole.admin) {
      return;
    }
    state = AsyncData<AdminSession?>(
      AdminSession(profile: profile, email: current.email),
    );
  }

  Future<AdminSession?> _loadAdminProfile() async {
    final user = _auth.currentSession?.user.id;
    final revision = _revision;
    try {
      final Profile profile = await _account.getMe();
      if (revision != _revision) return null;
      if (!_auth.hasSession && _sessionEnded) {
        throw const StoredSessionEndedException();
      }
      if (!_auth.hasSession || user != _auth.currentSession?.user.id) {
        return null;
      }
      if (profile.role != ProfileRole.admin) {
        await _auth.signOut();
        throw const AdminAccessDeniedException();
      }
      if (user != null && profile.id != user) {
        throw const ApiException(
          message: 'The Pelines server returned an invalid profile.',
        );
      }
      return AdminSession(profile: profile, email: _auth.currentUserEmail);
    } on ApiException catch (error) {
      if (revision != _revision) return null;
      if (!_auth.hasSession) {
        if (_sessionEnded) throw const StoredSessionEndedException();
        return null;
      }
      throw SessionVerificationException(error);
    }
  }
}

class AdminAccessDeniedException implements Exception {
  const AdminAccessDeniedException();

  @override
  String toString() => 'This account does not have administrator access.';
}

class StoredSessionEndedException implements Exception {
  const StoredSessionEndedException();
}

class SessionVerificationException extends ApiException {
  SessionVerificationException(ApiException failure)
    : super(message: failure.message, statusCode: failure.statusCode);
}
