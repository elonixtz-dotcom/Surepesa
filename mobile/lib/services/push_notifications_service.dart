import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../core/config.dart';
import 'notifications_api.dart';

String? _pushBillId(RemoteMessage message) {
  final value = message.data['pushBillSessionId'];
  return value != null && RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(value)
      ? value : null;
}

/// FCM is a delivery hint only: the secure SurePesa API provides payment details.
/// Web push permission is requested only from an explicit user action.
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
  bool _webOptIn = false;
  int _generation = 0;
  Future<void> _registrationQueue = Future<void>.value();

  bool get active => _started;

  Future<void> _initializeFirebase() async {
    if (Firebase.apps.isNotEmpty) return;
    if (kIsWeb) {
      await Firebase.initializeApp(options: const FirebaseOptions(
        apiKey: AppConfig.firebaseWebApiKey,
        appId: AppConfig.firebaseWebAppId,
        messagingSenderId: AppConfig.firebaseSenderId,
        projectId: AppConfig.firebaseProjectId,
        authDomain: AppConfig.firebaseWebAuthDomain,
        storageBucket: AppConfig.firebaseWebStorageBucket,
      ));
    } else {
      // Native apps require their separate Google/Firebase platform config files.
      await Firebase.initializeApp();
    }
  }

  /// Called directly by the enable-notifications button after authentication.
  Future<bool> enableWebNotifications() async {
    if (!kIsWeb || _stopping) return false;
    _webOptIn = true;
    await start();
    return _started;
  }

  Future<void> start() async {
    if (_started || _stopping || (kIsWeb && !_webOptIn)) return;
    final generation = ++_generation;
    try {
      await _initializeFirebase();
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (generation != _generation ||
          settings.authorizationStatus != AuthorizationStatus.authorized &&
              settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      final token = await messaging.getToken(
        vapidKey: kIsWeb ? AppConfig.firebaseVapidKey : null,
      );
      if (generation != _generation) return;
      if (token == null) return;
      await _register(token, generation);
      if (generation != _generation) return;
      _started = true;
      _refresh = messaging.onTokenRefresh.listen((token) => _register(token, generation));
      _foreground = FirebaseMessaging.onMessage.listen((message) {
        onForegroundMessage(
          message.notification?.title ?? 'SurePesa notification',
          message.notification?.body ?? 'Open SurePesa to review your notification.',
          _pushBillId(message),
        );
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
      // Missing Firebase configuration or unsupported web push must never break payments.
      _started = false;
    }
  }

  Future<void> refreshRegistration() async {
    if (!_started || _stopping) return;
    final generation = _generation;
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      if (generation != _generation ||
          settings.authorizationStatus == AuthorizationStatus.denied) {
        return;
      }
      final token = await FirebaseMessaging.instance.getToken(
        vapidKey: kIsWeb ? AppConfig.firebaseVapidKey : null,
      );
      if (token != null) await _register(token, generation);
    } catch (_) {
      // Retry on next resume or token refresh.
    }
  }

  Future<void> _register(String token, int generation) async {
    _registrationQueue = _registrationQueue.then((_) async {
      if (_stopping || generation != _generation) return;
      try {
        final platform = kIsWeb
            ? 'WEB'
            : defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';
        await _api.registerPushDevice(token: token, platform: platform);
        if (_stopping || generation != _generation) await _api.unregisterPushDevice(token);
      } catch (_) {
        // Backend may be temporarily unavailable. Retry next time.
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
    _webOptIn = false;
    try {
      if (Firebase.apps.isNotEmpty) {
        final token = await FirebaseMessaging.instance.getToken(
          vapidKey: kIsWeb ? AppConfig.firebaseVapidKey : null,
        );
        await _registrationQueue;
        if (token != null) await _api.unregisterPushDevice(token);
        try { await FirebaseMessaging.instance.deleteToken(); } catch (_) {}
      }
    } catch (_) {
      // Sign-out must still complete if FCM or the API is unavailable.
    } finally {
      _stopping = false;
    }
  }

  Future<void> dispose() async {
    await _refresh?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
  }
}
