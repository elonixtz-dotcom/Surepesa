import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../core/theme.dart';
import '../services/api_client.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/keypad.dart';
import 'pay/pay_widgets.dart';

/// Shown when a saved session is reopened, or after a while in the background: the
/// transaction PIN unlocks the app. Wrong attempts count towards the same lockout as payments.
class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key});

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  String _pin = '';
  int _shake = 0;
  bool _busy = false;
  bool _locked = false;
  String? _error;
  bool _biometricTried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  /// Fingerprint / face unlock, when the user turned it on (native only). The session
  /// was already restored locally, so a pass just opens the UI; payments still verify
  /// the PIN server-side. Failing or dismissing leaves the PIN screen as the fallback.
  Future<void> _tryBiometric() async {
    if (kIsWeb || _biometricTried) return;
    final app = AppScope.read(context);
    if (!app.biometricUnlock || app.stage != AppStage.locked) return;
    _biometricTried = true;
    try {
      final ok = await LocalAuthentication().authenticate(
        localizedReason: 'Unlock SurePesa',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
      if (ok && mounted) app.unlockLocally();
    } catch (_) {
      // No biometrics enrolled or dismissed — stay on the PIN screen.
    }
  }

  void _digit(String d) {
    if (_busy || _locked || _pin.length >= 6) return;
    setState(() {
      _pin += d;
      _error = null;
    });
  }

  void _back() {
    if (_busy || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    if (_busy || _locked) return;
    if (validatePinFormat(_pin) case final message?) {
      setState(() {
        _error = message;
        _shake++;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.read(context).unlock(_pin);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _locked = e.code == 'PIN_LOCKED';
        _pin = '';
        _shake++;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final name = app.me?.displayName;
    return Scaffold(
      backgroundColor: SpColors.ink,
      body: KeypadKeys(
        onDigit: _digit,
        onBackspace: _back,
        onEnter: _submit,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        InitialsAvatar(name: name, size: 44, onDark: true),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Welcome back', style: TextStyle(color: SpColors.inkMutedOnDark, fontSize: 12)),
                              Text(
                                name ?? 'SurePesa',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                        const SurePesaLogo(size: 18, onDark: true),
                      ],
                    ),
                    const SizedBox(height: 44),
                    const Text(
                      'Enter your SurePesa PIN',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 22),
                    PinDots(length: _pin.length, shake: _shake, error: _error != null, dark: true),
                    SizedBox(
                      height: 40,
                      child: Center(
                        child: _busy
                            ? const SizedBox(
                                width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: SpColors.tealLight))
                            : Text(
                                _error ?? '',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                    SpKeypad(
                      dark: true,
                      enabled: !_locked && !_busy,
                      onDigit: _digit,
                      onBackspace: _back,
                      onClear: () => setState(() => _pin = ''),
                      extraKey: !kIsWeb && app.biometricUnlock ? 'Fingerprint' : null,
                      onExtra: () {
                        _biometricTried = false;
                        _tryBiometric();
                      },
                    ),
                    const SizedBox(height: 18),
                    AnimatedOpacity(
                      opacity: _pin.length >= 4 ? 1 : 0.45,
                      duration: const Duration(milliseconds: 200),
                      child: FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                        onPressed: _locked || _busy || _pin.length < 4 ? null : _submit,
                        child: const Text('Unlock'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy ? null : () => app.signOut(),
                      style: TextButton.styleFrom(foregroundColor: SpColors.inkMutedOnDark),
                      child: Text(name == null ? 'Sign out' : 'Not ${name.split(' ').first}? Sign out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
