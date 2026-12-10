import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/app_config.dart';
import 'core/time/pelines_time.dart';
import 'features/auth/data/secure_session_storage.dart';
import 'features/auth/providers/auth_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PelinesTime.initialize();

  LocalStorage? sessionStorage;
  try {
    AppConfig.validate();
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android)) {
      sessionStorage = SecureSessionStorage(projectUrl: AppConfig.supabaseUrl);
    }
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
      debug: false,
      authOptions: FlutterAuthClientOptions(localStorage: sessionStorage),
    );
  } on Object catch (error, stackTrace) {
    if (kDebugMode) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stackTrace),
      );
    }
    runApp(ConfigurationErrorApp(message: error.toString()));
    return;
  }

  runApp(
    ProviderScope(
      overrides: [authLocalStorageProvider.overrideWithValue(sessionStorage)],
      child: const PelinesAdminApp(),
    ),
  );
}

class ConfigurationErrorApp extends StatelessWidget {
  const ConfigurationErrorApp({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}
