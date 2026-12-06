import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'notifications_api.dart';

/// Background FCM handler. Payloads are deliberately data-only navigation hints.
@pragma('vm:entry-point')
Future<void> surePesaFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Native Firebase configuration is installed as part of the platform setup.
  }
}

/// Optional FCM integration. The in-app notification inbox remains authoritative.
class PushNotificationService {
  PushNotificationService(this._api);

  final NotificationsApi _api;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  bool _started = false;
  String? _registeredToken;

  Future<bool> start({required void Function(Map<String, dynamic>) onMessage}) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return false;
    if (_started) return true;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(surePesaFirebaseBackgroundHandler);
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return false;
      final token = await messaging.getToken();
      if (token != null) await _register(token);
      _tokenSubscription = messaging.onTokenRefresh.listen((value) {
        unawaited(_register(value));
      });
      _messageSubscription = FirebaseMessaging.onMessage.listen((message) {
        onMessage(message.data);
      });
      _started = true;
      return true;
    } catch (_) {
      // No Firebase project/config yet: continue using the existing in-app inbox.
      return false;
    }
  }

  Future<void> _register(String token) async {
    final platform = Platform.isIOS ? 'IOS' : 'ANDROID';
    await _api.registerPushDevice(token: token, platform: platform);
    _registeredToken = token;
  }

  Future<void> stop() async {
    await _tokenSubscription?.cancel();
    await _messageSubscription?.cancel();
    _tokenSubscription = null;
    _messageSubscription = null;
    final token = _registeredToken;
    _registeredToken = null;
    if (token != null) {
      try { await _api.unregisterPushDevice(token); } catch (_) { /* server-side revocation can be retried on next sign-in */ }
    }
    _started = false;
  }
}
