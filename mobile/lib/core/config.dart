import 'package:flutter/foundation.dart';

/// Build-time configuration. Override with --dart-define, e.g.
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.20:4000
///
/// The web build is always served behind rewrites that send /v1 and /auth to the SurePesa API
/// (see web/vercel.json), so in a browser both are same-origin and the Neon Auth session
/// cookie stays first-party.
class AppConfig {
  static const _apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:4000', // the host machine, from the Android emulator
  );

  // The Neon Auth of the database branch the live API uses (Neon branch "staging").
  static const _authBaseUrl = String.fromEnvironment(
    'NEON_AUTH_BASE_URL',
    defaultValue:
        'https://ep-misty-sunset-b53hcj2o.neonauth.c-7.us-east-2.aws.neon.tech/neondb/auth',
  );

  /// Modules outside the MVP V2 scope. The API only mounts them when its matching
  /// FEATURE_* variable is 'true' (default off), so the app hides them unless the build
  /// is made with the same flag, e.g. --dart-define=FEATURE_CARDS=true.
  /// Demo mode: synthetic recorded data, no network (see lib/demo/demo_client.dart).
  static const demo = bool.fromEnvironment('DEMO');

  static const cardsEnabled = bool.fromEnvironment('FEATURE_CARDS');
  static const escrowEnabled = bool.fromEnvironment('FEATURE_ESCROW');
  static const borderlessEnabled = bool.fromEnvironment('FEATURE_BORDERLESS');

  /// Google Cloud project number linked to Play, for Play Integrity (Android).
  /// 0 (the default) leaves integrity off, so the app sends no attestation header.
  /// Build with --dart-define=INTEGRITY_CLOUD_PROJECT_NUMBER=123456789012 to enable it.
  static const integrityProjectNumber =
      int.fromEnvironment('INTEGRITY_CLOUD_PROJECT_NUMBER', defaultValue: 0);


  /// Public Firebase Web configuration. These identifiers are not service-account credentials.
  static const firebaseWebApiKey = 'AIzaSyDALojVC5bFGU4q9ey5ArTLjJvd9LpvzN0';
  static const firebaseWebAppId = '1:414115581585:web:ae616d7b2186542cba3930';
  static const firebaseSenderId = '414115581585';
  static const firebaseProjectId = 'surepesa';
  static const firebaseWebAuthDomain = 'surepesa.firebaseapp.com';
  static const firebaseWebStorageBucket = 'surepesa.firebasestorage.app';
  static const firebaseVapidKey = 'BIBnvPqHsSN6ZFkQfjx4gJTl5HTJg_TeRR4zYwTpWXIGE2SlOBL_Xs_jgLM_yi3Bp3jeRHCwjdLrxYwLuc7DwAY';

  /// SurePesa API.
  static String get apiBaseUrl => kIsWeb ? Uri.base.origin : _apiBaseUrl;

  /// Neon Auth (Managed Better Auth): direct on mobile, through the API's /auth proxy on the web.
  static String get authBaseUrl => kIsWeb ? '${Uri.base.origin}/auth' : _authBaseUrl;
}
