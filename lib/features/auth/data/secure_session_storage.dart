import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase owns token rotation. This adapter only changes where its session
/// JSON is stored on mobile, and migrates the SDK's previous storage once.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({
    required String projectUrl,
    this._secure = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
    LocalStorage? legacy,
  }) : _key = 'pelines.auth.session.${Uri.parse(projectUrl).host}',
       _legacy =
           legacy ??
           SharedPreferencesLocalStorage(
             persistSessionKey:
                 'sb-${Uri.parse(projectUrl).host.split('.').first}-auth-token',
           );

  final FlutterSecureStorage _secure;
  final String _key;
  final LocalStorage _legacy;
  Future<void> _pending = Future.value();

  Future<void> _serialize(Future<void> Function() action) {
    final operation = _pending.then((_) => action());
    // A platform write failure must not prevent later updates or removal.
    _pending = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  @override
  Future<void> initialize() => _serialize(() async {
    await _legacy.initialize();
    final current = await _secure.read(key: _key);
    final previous = await _legacy.accessToken();
    if (previous == null) return;
    if (current == null) {
      await _secure.write(key: _key, value: previous);
      if (await _secure.read(key: _key) != previous) {
        throw StateError('Could not verify secure session storage.');
      }
    }
    await _legacy.removePersistedSession();
  });

  @override
  Future<String?> accessToken() async {
    await _pending;
    return _secure.read(key: _key);
  }

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<void> persistSession(String persistSessionString) =>
      _serialize(() => _secure.write(key: _key, value: persistSessionString));

  @override
  Future<void> removePersistedSession() => _serialize(() async {
    try {
      await _legacy.removePersistedSession();
    } finally {
      await _secure.delete(key: _key);
    }
  });
}
