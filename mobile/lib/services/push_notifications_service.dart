import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'notifications_api.dart';

String? _pushBillId(RemoteMessage message) {
  final value = message.data['pushBillSessionId'];
  return value != null && RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(value)
      ? value : null;
}

/// FCM transport for authenticated devices. Financial details are fetched from
/// SurePesa after opening the app; push payloads are routing hints only.
class PushNotificationsService {
  PushNotificationsService(this._api, {required this.onPushBillTap, required this.onForegroundMessage});

  final void Function(String sessionId) onPushBillTap;
  final void Function(String title, String body, String? sessionId) onForegroundMessage;

  final NotificationsApi _api;
  StreamSubscription<String>? _refresh;
  StreamSubscription<RemoteMessage>? _foreground;
  StreamSubscription<RemoteMessage>? _opened;
  bool _started = false;
  bool _stopping = false;
  int _generation = 0;
  Future<void> _registrationQueue = Future<void>.value();

  Future<void> start() async {
    if (kIsWeb || _started || _stopping) return;
    final generation = ++_generation;
    try {
      // Native google-services.json / GoogleService-Info.plist must be configured.
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (generation != _generation || settings.authorizationStatus == AuthorizationStatus.denied) return;
      _started = true;
      final token = await messaging.getToken();
      if (generation != _generation) return;
      if (token != null) await _register(token, generation);
      _refresh = messaging.onTokenRefresh.listen((token) => _register(token, generation));
      _foreground = FirebaseMessaging.onMessage.listen((message) {
        final title = message.notification?.title ?? 'SurePesa notification';
        final body = message.notification?.body ?? 'Open SurePesa to view the latest activity.';
        onForegroundMessage(title, body, _pushBillId(message));
      });
      _opened = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        final id = _pushBillId(message);
        if (id != null) onPushBillTap(id);
      });
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        final id = _pushBillId(initial);
        if (id != null) onPushBillTap(id);
      }
    } catch (_) {
      // Missing Firebase project files/credentials must not prevent sign-in or payments.
      return;
    }
  }

  /// Refresh registration after the app returns from background or connectivity resumes.
  Future<void> refreshRegistration() async {
    if (kIsWeb || !_started || _stopping) return;
    final generation = _generation;
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      if (generation != _generation || settings.authorizationStatus == AuthorizationStatus.denied) return;
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) await _register(token, generation);
    } catch (_) {
      // The next resume or FCM token refresh will retry.
    }
  }

  Future<void> _register(String token, int generation) async {
    _registrationQueue = _registrationQueue.then((_) async {
      if (_stopping || generation != _generation) return;
      try {
        final platform = defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';
        await _api.registerPushDevice(token: token, platform: platform);
        // If logout/account switching began while the request was in flight, revoke it again.
        if (_stopping || generation != _generation) await _api.unregisterPushDevice(token);
      } catch (_) {
        // Retry registration on the next app start/token refresh.
      }
    });
    await _registrationQueue;
  }

  Future<void> stop() async {
    _stopping = true;
    _generation++;
    await _refresh?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
    _refresh = null;
    _foreground = null;
    _opened = null;
    _started = false;
    if (kIsWeb) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      // Wait for any in-flight registration, then revoke before local token deletion.
      await _registrationQueue;
      if (token != null) await _api.unregisterPushDevice(token);
    } catch (_) {
      // Continue with local token deletion even if the backend is temporarily unreachable.
    } finally {
      try { await FirebaseMessaging.instance.deleteToken(); } catch (_) {}
      _started = false;
      _stopping = false;
    }
  }

  Future<void> dispose() async {
    await _refresh?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
  }
}
