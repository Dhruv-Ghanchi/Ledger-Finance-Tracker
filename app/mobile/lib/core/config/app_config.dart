import 'package:flutter/foundation.dart';

/// Centralized build-time configuration, overridable via --dart-define.
///
/// BACKEND_URL has no production default on purpose: the old Render API is
/// not compatible with the v2 (Postgres) backend. Release builds must pass it;
/// debug builds fall back to a local backend on the Android emulator.
///
///   flutter run --dart-define=BACKEND_URL=http://10.0.2.2:8000/api
///   flutter build apk --release \r
///     --dart-define=BACKEND_URL=https://api.STAGING_DOMAIN/api \r
///     --dart-define=RAZORPAY_KEY_ID=rzp_test_xxxxxxxxxxxx
class AppConfig {
  static const String _backendUrl = String.fromEnvironment('BACKEND_URL');

  static String get backendUrl {
    if (_backendUrl.isNotEmpty) return _backendUrl;
    if (kReleaseMode) {
      throw StateError('BACKEND_URL is not set. Build with --dart-define=BACKEND_URL=https://<api-host>/api');
    }
    return 'http://10.0.2.2:8000/api';
  }

  /// Public web app, used for the Terms and Privacy pages (single source of
  /// truth for legal text). Override with --dart-define=WEB_URL=...
  static const String webUrl = String.fromEnvironment(
    'WEB_URL',
    defaultValue: 'https://ledger-dhruv-ghanchi.vercel.app',
  );

  /// Fallback only: the API returns the key to use with each checkout, so
  /// builds can't end up in a different Razorpay mode than the server.
  static const String razorpayKeyId = String.fromEnvironment('RAZORPAY_KEY_ID');
}
