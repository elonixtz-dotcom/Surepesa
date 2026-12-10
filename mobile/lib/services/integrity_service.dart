import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/config.dart';

/// Play Integrity on Android: fetches a Google-signed attestation that the device is genuine and
/// untampered, bound to a per-request hash. The SurePesa API verifies it before allowing login and
/// payments (see docs/play-integrity-design.md and backend/src/services/play-integrity.ts).
///
/// Inert unless configured: without a Cloud project number (`--dart-define=
/// INTEGRITY_CLOUD_PROJECT_NUMBER=…`) [configured] is false and [token] returns null, so the app
/// adds no integrity header and the server stays in its no-op mode.
class IntegrityService {
  IntegrityService._();

  static final IntegrityService instance = IntegrityService._();

  static const _channel = MethodChannel('surepesa/play_integrity');

  bool _prepared = false;
  Future<void>? _preparing;

  /// Only on a real Android build with a Cloud project number configured.
  bool get configured =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      AppConfig.integrityProjectNumber > 0;

  /// Warms up the Standard Integrity token provider. Safe to call more than once; cheap no-op when
  /// not configured. Call it early (app start) so the first token request is fast.
  Future<void> prepare() async {
    if (!configured || _prepared) return;
    _preparing ??= _doPrepare();
    await _preparing;
  }

  Future<void> _doPrepare() async {
    try {
      await _channel.invokeMethod<void>('prepare', {
        'cloudProjectNumber': AppConfig.integrityProjectNumber,
      });
      _prepared = true;
    } catch (_) {
      // Leave unprepared; a later token() call retries prepare().
      _prepared = false;
      _preparing = null;
    }
  }

  /// An integrity token bound to [requestHash], or null if integrity is unavailable (not
  /// configured, no Play Services, or a transient error). The caller sends it as `X-Integrity-Token`;
  /// a null means no header, and the server decides how to treat the missing attestation.
  Future<String?> token(String requestHash) async {
    if (!configured) return null;
    await prepare();
    if (!_prepared) return null;
    try {
      return await _channel.invokeMethod<String>('token', {'requestHash': requestHash});
    } catch (_) {
      return null;
    }
  }
}
