import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/config.dart';
import '../demo/demo_client.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/bills_api.dart';
import '../services/borderless_api.dart';
import '../services/cards_api.dart';
import '../services/circles_api.dart';
import '../services/escrow_api.dart';
import '../services/kyc_api.dart';
import '../services/notifications_api.dart';
import '../services/push_notifications_service.dart';
import '../services/payments_api.dart';
import '../services/pushbill_api.dart';
import 'models.dart';

enum AppStage { starting, signedOut, onboarding, setPin, locked, ready, suspended }

/// App-wide session state: who is signed in and their SurePesa account.
class AppState extends ChangeNotifier {
  /// Set only in demo builds; the const check lets release builds drop the demo code.
  static final DemoBackend? _demo = AppConfig.demo ? DemoBackend() : null;

  AppState({AuthService? auth}) : auth = auth ?? AuthService(client: _demo?.client) {
    api = ApiClient(this.auth, client: _demo?.client);
    payments = PaymentsApi(api);
    cards = CardsApi(api);
    pushBills = PushBillApi(api);
    circles = CirclesApi(api);
    escrow = EscrowApi(api);
    borderless = BorderlessApi(api);
    notifications = NotificationsApi(api);
    pushNotifications =
        PushNotificationsService(notifications, onPushBillTap: queuePushBillNavigation, onForegroundMessage: queueForegroundNotification);
    kyc = KycApi(api);
    bills = BillsApi(api);
    api.onSuspended = (message) {
      suspendedMessage = message;
      _setStage(AppStage.suspended);
    };
  }

  /// The server's explanation while the account is suspended (stage [AppStage.suspended]).
  String? suspendedMessage;

  final AuthService auth;
  late final ApiClient api;
  late final PaymentsApi payments;
  late final CardsApi cards;
  late final PushBillApi pushBills;
  late final CirclesApi circles;
  late final EscrowApi escrow;
  late final BorderlessApi borderless;
  late final NotificationsApi notifications;
  late final PushNotificationsService pushNotifications;
  bool _pushStartPending = false;
  String? _pendingPushBillSessionId;
  ({String title, String body, String? sessionId})? _pendingForegroundNotification;

  void queueForegroundNotification(String title, String body, String? sessionId) {
    if (stage == AppStage.signedOut || stage == AppStage.onboarding || stage == AppStage.setPin) return;
    _pendingForegroundNotification = (title: title, body: body, sessionId: sessionId);
    notifyListeners();
  }

  ({String title, String body, String? sessionId})? takeForegroundNotification() {
    final value = _pendingForegroundNotification;
    _pendingForegroundNotification = null;
    return value;
  }

  void queuePushBillNavigation(String id) {
    _pendingPushBillSessionId = id;
    notifyListeners();
  }

  String? takePendingPushBillNavigation() {
    final id = _pendingPushBillSessionId;
    _pendingPushBillSessionId = null;
    return id;
  }

  late final KycApi kyc;
  late final BillsApi bills;

  AppStage stage = AppStage.starting;
  Me? me;

  /// Optional modules the API serves for this account.
  AppFeatures get features => me?.features ?? AppFeatures.fallback;

  /// A restored session opens locked, and so does every return to the app: leaving it (home
  /// button, another app, another browser tab) locks it at once, so a stolen phone or a shared
  /// computer never reopens on someone's balance.
  bool _locked = false;

  /// Screens SurePesa itself opens outside the app (the phone's contact picker) don't count as leaving.
  int _awayForApp = 0;

  /// Runs [task] while SurePesa has sent the user to a system screen of its own, without locking.
  Future<T> whileAway<T>(Future<T> Function() task) async {
    _awayForApp++;
    try {
      return await task();
    } finally {
      _awayForApp--;
    }
  }

  /// Biometric (fingerprint/face) unlock. Native-only; on the web it stays off.
  static const _biometricKey = 'surepesa_biometric_unlock';
  final _biometricStorage = const FlutterSecureStorage();

  /// True when the user turned on biometric unlock on this device. Payments still
  /// ask for the PIN — this only replaces the PIN at the lock screen.
  bool biometricUnlock = false;

  Future<void> setBiometricUnlock(bool enable) async {
    biometricUnlock = enable;
    await _biometricStorage.write(key: _biometricKey, value: enable ? '1' : '0');
    notifyListeners();
  }

  /// Biometrics passed at the lock screen. The session was already restored locally,
  /// so this only opens the UI — moving money still verifies the PIN server-side.
  void unlockLocally() {
    _locked = false;
    if (me != null) _applyMe(me!);
  }

  /// Bumped whenever money moves, so lists of receipts know to reload.
  int activityVersion = 0;

  Future<void> start() async {
    biometricUnlock = !kIsWeb && (await _biometricStorage.read(key: _biometricKey)) == '1';
    if (await auth.restore()) {
      _locked = true;
      try {
        await refresh();
        return;
      } on AuthException {
        // Saved session is no longer valid: fall through to sign-in.
      } on ApiException catch (e) {
        if (e.code == 'ACCOUNT_SUSPENDED') return; // onSuspended already showed the notice
        // Offline or server error: show sign-in so the user can retry.
      }
    }
    _setStage(AppStage.signedOut);
  }

  Future<void> signIn(String email, String password) async {
    await auth.signIn(email: email, password: password);
    await refresh();
  }

  Future<void> signUp(String name, String email, String password) async {
    await auth.signUp(name: name, email: email, password: password);
    await refresh();
  }

  Future<void> completeOnboarding({
    required String firstName,
    required String lastName,
    required String phoneNumber,
  }) async {
    final data = await api.post('/v1/me/onboarding', {
      'firstName': firstName,
      'lastName': lastName,
      'phoneNumber': phoneNumber,
    });
    _applyMe(Me.fromJson(data));
  }

  /// Reloads the account from the server — the server is the source of truth for balances.
  Future<void> refresh() async {
    try {
      _applyMe(Me.fromJson(await api.get('/v1/me')));
    } on AuthException catch (e) {
      if (e.sessionExpired) _setStage(AppStage.signedOut);
      rethrow;
    }
  }

  /// Sets (or, with [currentPin], changes) the transaction PIN.
  Future<void> setPin(String pin, {String? currentPin}) async {
    await payments.setPin(pin, currentPin: currentPin);
    await refresh();
  }

  /// Call after a payment: reloads the balance and tells history lists to refresh.
  Future<void> paymentMade() async {
    activityVersion++;
    try {
      await refresh();
    } catch (_) {
      notifyListeners();
    }
  }

  /// Unlocks with the transaction PIN; throws the server's WRONG_PIN / PIN_LOCKED.
  Future<void> unlock(String pin) async {
    await payments.verifyPin(pin);
    _locked = false;
    if (me != null) _applyMe(me!);
  }

  /// Called from the app lifecycle as soon as the app is hidden. Locking now, not on return,
  /// means the app switcher's snapshot shows the lock screen rather than the balance.
  void backgrounded() {
    if (stage != AppStage.ready || _awayForApp > 0) return;
    _locked = true;
    _setStage(AppStage.locked);
  }

  void resumed() {
    if (stage != AppStage.ready) return;
    // Refresh the FCM token/registration after connectivity or OS token changes.
    unawaited(pushNotifications.refreshRegistration());
  }

  Future<void> signOut() async {
    await pushNotifications.stop();
    await auth.signOut();
    _locked = false;
    biometricUnlock = false;
    await _biometricStorage.delete(key: _biometricKey);
    me = null;
    suspendedMessage = null;
    _pendingPushBillSessionId = null;
    _pendingForegroundNotification = null;
    _setStage(AppStage.signedOut);
  }

  void _applyMe(Me value) {
    me = value;
    suspendedMessage = null;
    final nextStage = switch (value) {
      Me(needsOnboarding: true) => AppStage.onboarding,
      Me(hasPin: false) => AppStage.setPin,
      _ when _locked => AppStage.locked,
      _ => AppStage.ready,
    };
    _setStage(nextStage);
    if (!AppConfig.demo && nextStage == AppStage.ready && !_pushStartPending) {
      _pushStartPending = true;
      pushNotifications.start().whenComplete(() => _pushStartPending = false);
    }
  }

  void _setStage(AppStage value) {
    stage = value;
    notifyListeners();
  }
}

/// Exposes [AppState] to the widget tree and rebuilds dependents when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
