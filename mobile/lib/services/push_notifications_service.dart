import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../core/firebase_web_config.dart';
import 'notifications_api.dart';

String? _pushBillId(RemoteMessage message) {
  final value = message.data['pushBillSessionId'];
  return value is String && RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(value)
      ? value : null;
}

/// FCM transport for authenticated devices. Alerts are routing hints, not consent.
/// Web prompts are initiated only by an explicit action in the Notifications screen.
class PushNotificationsService {
  PushNotificationsService(this._api, {required this.onPushBillTap, required this.onForegroundMessage});

  final void Function(String sessionId) onPushBillTap;
  final void Function(String title, String body, String? sessionId) onForegroundMessage;

  final NotificationsApi _api;
  StreamSubscription<String>? _refresh;
  StreamSubscription<RemoteMessage>? _foreground;
  StreamSubscription<RemoteMessage>? _opened;
  bool _started = false;
  bool _starting = false;
  bool _stopping = false;
  int _generation = 0;
  String? _registeredToken;
  Future<void> _registrationQueue = Future<void>.value();

  Future<String?> _token(FirebaseMessaging messaging) =>
      messaging.getToken(vapidKey: kIsWeb ? surePesaWebVapidKey : null);

  Future<bool> start({bool prompt = false}) async {
    if (_stopping || _starting) return false;
    if (_started) return refreshRegistration();
    _starting = true;
    final generation = ++_generation;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: kIsWeb ? surePesaWebFirebaseOptions : null);
      }
      if (generation != _generation) return false;
      final messaging = FirebaseMessaging.instance;
      if (!await messaging.isSupported() || generation != _generation) return false;
      final settings = !kIsWeb || prompt
          ? await messaging.requestPermission(alert: true, badge: true, sound: true)
          : await messaging.getNotificationSettings();
      if (generation != _generation ||
          (settings.authorizationStatus != AuthorizationStatus.authorized &&
           settings.authorizationStatus != AuthorizationStatus.provisional)) return false;
      final token = await _token(messaging);
      if (generation != _generation || token == null) return false;
      if (!await _register(token, generation) || generation != _generation) return false;
      _started = true;
      _refresh = messaging.onTokenRefresh.listen((token) {
        unawaited(_register(token, generation).then<void>((_) {}));
      }, onError: (Object _) {});
      _foreground = FirebaseMessaging.onMessage.listen((message) {
        if (generation != _generation || _stopping) return;
        onForegroundMessage(
          message.notification?.title ?? 'SurePesa notification',
          message.notification?.body ?? 'Open SurePesa to view the latest activity.',
          _pushBillId(message),
        );
      }, onError: (Object _) {});
      if (!kIsWeb) {
        _opened = FirebaseMessaging.onMessageOpenedApp.listen((message) {
          if (generation != _generation || _stopping) return;
          final id = _pushBillId(message);
          if (id != null) onPushBillTap(id);
        });
        final initial = await messaging.getInitialMessage();
        if (generation == _generation && initial != null) {
          final id = _pushBillId(initial);
          if (id != null) onPushBillTap(id);
        }
      }
      return generation == _generation;
    } catch (_) {
      // Optional notifications must not prevent sign-in or payments.
      return false;
    } finally {
      _starting = false;
    }
  }

  /// Recheck browser/OS permission and refresh authenticated device registration.
  Future<bool> refreshRegistration() async {
    if (!_started || _stopping) return false;
    final generation = _generation;
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.getNotificationSettings();
      if (generation != _generation) return false;
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        final old = _registeredToken;
        if (old != null) await _api.unregisterPushDevice(old);
        _registeredToken = null;
        return false;
      }
      final token = await _token(messaging);
      return token != null && generation == _generation && await _register(token, generation);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _register(String token, int generation) async {
    var registered = false;
    _registrationQueue = _registrationQueue.then((_) async {
      if (_stopping || generation != _generation) return;
      try {
        final platform = kIsWeb ? 'WEB' : (defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID');
        final old = _registeredToken;
        await _api.registerPushDevice(token: token, platform: platform);
        if (_stopping || generation != _generation) {
          await _api.unregisterPushDevice(token);
          return;
        }
        _registeredToken = token;
        if (old != null && old != token) {
          try { await _api.unregisterPushDevice(old); } catch (_) {}
        }
        registered = true;
      } catch (_) {
        // Resume or a subsequent explicit enable action can retry.
      }
    });
    await _registrationQueue;
    return registered;
  }

  Future<void> stop() async {
    _stopping = true;
    _generation++;
    try {
      await _refresh?.cancel();
      await _foreground?.cancel();
      await _opened?.cancel();
      _refresh = null;
      _foreground = null;
      _opened = null;
      _started = false;
      await _registrationQueue;
      final old = _registeredToken;
      if (old != null) {
        try { await _api.unregisterPushDevice(old); } catch (_) {}
      }
      if (Firebase.apps.isNotEmpty) {
        try { await FirebaseMessaging.instance.deleteToken(); } catch (_) {}
      }
    } finally {
      _registeredToken = null;
      _started = false;
      _stopping = false;
    }
  }

  Future<void> dispose() async {
    _generation++;
    await _refresh?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
  }
}
