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

  Future<void> start() async {
    if (kIsWeb || _started) return;
    try {
      // Native google-services.json / GoogleService-Info.plist must be configured.
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      _started = true;
      final token = await messaging.getToken();
      if (token != null) await _register(token);
      _refresh = messaging.onTokenRefresh.listen((token) => _register(token));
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

  Future<void> _register(String token) async {
    try {
      final platform = defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';
      await _api.registerPushDevice(token: token, platform: platform);
    } catch (_) {
      // Retry registration on the next app start/token refresh.
    }
  }

  Future<void> stop() async {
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
      if (token != null) await _api.unregisterPushDevice(token);
    } catch (_) {
      // Server-side account revocation remains authoritative.
    }
  }

  Future<void> dispose() async {
    await _refresh?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
  }
}
