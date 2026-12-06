import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/payment_models.dart';
import 'confirm_screen.dart';
import 'pay_form_screen.dart';

/// Scan to pay: the camera reads a SurePesa QR code, the API says what it is, and the app
/// opens the right next step. Nothing is paid until the customer confirms with their PIN.
///
///   a customer's code         -> Send money, number filled in
///   a merchant's printed code -> Pay merchant, code filled in; the customer types the amount
///   an exact-amount request   -> straight to the confirmation, amount locked
class ScanQrScreen extends StatefulWidget {
  const ScanQrScreen({super.key});

  @override
  State<ScanQrScreen> createState() => _ScanQrScreenState();
}

class _ScanQrScreenState extends State<ScanQrScreen> with SingleTickerProviderStateMixin {
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
    autoStart: true,
  );
  late final AnimationController _line = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  bool _busy = false;
  String? _error;
  String? _lastPayload;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _line.value = 0.5;
    } else if (!_line.isAnimating) {
      _line.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _line.dispose();
    unawaited(_camera.dispose());
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final payload = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
    if (payload == null || payload.isEmpty) return;
    // The same unreadable code keeps arriving while it is in view: report it once.
    if (payload == _lastPayload && _error != null) return;
    _lastPayload = payload;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final code = await AppScope.read(context).payments.resolveQr(payload);
      if (!mounted) return;
      await _camera.stop();
      if (!mounted) return;
      await openScannedCode(context, code, replace: true);
    } catch (e) {
      if (mounted) setState(() => _error = e is FormatException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _enterCode() {
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const PayFormScreen(flow: PayFlow.merchant)));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final box = (size.shortestSide * 0.68).clamp(200.0, 300.0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _camera,
            onDetect: _onDetect,
            errorBuilder: (context, error) => _CameraProblem(error: error, onEnterCode: _enterCode),
            placeholderBuilder: (context) => const ColoredBox(color: Colors.black),
          ),
          // Dim everything except the square the code should sit in. Hidden while the camera
          // cannot start, so the explanation stands on its own.
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _camera,
            builder: (context, state, child) => state.error == null ? child! : const SizedBox.shrink(),
            child: Stack(fit: StackFit.expand, children: [
              IgnorePointer(child: CustomPaint(painter: _Viewfinder(box: box))),
              IgnorePointer(
                child: Center(
                  child: SizedBox.square(
                    dimension: box,
                    child: AnimatedBuilder(
                      animation: _line,
                      builder: (context, _) => Align(
                        alignment: Alignment(0, -0.9 + 1.8 * _line.value),
                        child: Container(
                          height: 2,
                          margin: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              SpColors.tealLight.withValues(alpha: 0),
                              SpColors.tealLight,
                              SpColors.tealLight.withValues(alpha: 0),
                            ]),
                            boxShadow: [BoxShadow(color: SpColors.teal.withValues(alpha: 0.6), blurRadius: 12)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                      ),
                      const Expanded(
                        child: Text(
                          'Scan to pay',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                      // Browsers cannot switch the torch on, so it is offered on phones only.
                      if (!kIsWeb)
                        ValueListenableBuilder<MobileScannerState>(
                          valueListenable: _camera,
                          builder: (context, state, _) => IconButton(
                            tooltip: state.torchState == TorchState.on ? 'Turn light off' : 'Turn light on',
                            onPressed: state.torchState == TorchState.unavailable ? null : _camera.toggleTorch,
                            icon: Icon(
                              state.torchState == TorchState.on ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                              color: Colors.white,
                            ),
                          ),
                        )
                      else
                        const SizedBox(width: 48),
                    ],
                  ),
                ),
                const Spacer(),
                ValueListenableBuilder<MobileScannerState>(
                  valueListenable: _camera,
                  builder: (context, state, child) => state.error == null ? child! : const SizedBox.shrink(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                    child: Column(
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: _busy
                              ? const _Hint(key: ValueKey('busy'), icon: null, text: 'Reading the code…')
                              : _error != null
                                  ? _Hint(key: ValueKey(_error), icon: Icons.error_outline_rounded, text: _error!, tone: SpColors.negative)
                                  : const _Hint(
                                      key: ValueKey('idle'),
                                      icon: Icons.qr_code_2_rounded,
                                      text: 'Point your camera at a SurePesa QR code at the till, on a receipt or on a friend’s phone.',
                                    ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _enterCode,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: const Color(0x331D140E),
                              side: const BorderSide(color: Color(0x66FFFFFF)),
                              minimumSize: const Size.fromHeight(52),
                            ),
                            icon: const Icon(Icons.keyboard_rounded),
                            label: const Text('Enter a merchant code instead'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Sends a scanned code to the right step of the payment. With [replace], the scanner itself
/// is swapped out, so Back from the next step returns to where the customer started.
Future<void> openScannedCode(BuildContext context, ScannedCode code, {bool replace = false}) async {
  final navigator = Navigator.of(context);
  Future<void> go(Widget screen) => replace
      ? navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => screen))
      : navigator.push(MaterialPageRoute<void>(builder: (_) => screen));

  switch (code) {
    case ScannedPerson(:final phone):
      await go(PayFormScreen(flow: PayFlow.send, initialTarget: phone));
    case ScannedMerchant(:final merchantCode, :final amount, :final qrToken):
      if (amount == null) {
        // A printed shop code: the customer types the amount.
        await go(PayFormScreen(flow: PayFlow.merchant, initialTarget: merchantCode, qrToken: qrToken));
      } else {
        final request = PaymentRequest(flow: PayFlow.merchant, amount: amount, merchantCode: merchantCode, qrToken: qrToken);
        final quote = await AppScope.read(context).payments.quote(request);
        await go(ConfirmScreen(request: request, quote: quote));
      }
    case ScannedPaymentRequest(:final checkoutToken, :final merchantCode, :final amount):
      final request = PaymentRequest(flow: PayFlow.merchant, amount: amount, merchantCode: merchantCode, checkoutToken: checkoutToken);
      final quote = await AppScope.read(context).payments.quote(request);
      await go(ConfirmScreen(request: request, quote: quote));
  }
}

class _Hint extends StatelessWidget {
  const _Hint({super.key, required this.icon, required this.text, this.tone});

  final IconData? icon;
  final String text;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xCC1D140E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone?.withValues(alpha: 0.6) ?? const Color(0x22FFFFFF)),
      ),
      child: Row(
        children: [
          if (icon == null)
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: SpColors.tealLight))
          else
            Icon(icon, color: tone == null ? SpColors.tealLight : const Color(0xFFFFB4AB), size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.35))),
        ],
      ),
    );
  }
}

/// No camera, or no permission: say what happened and offer the typed route.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.error, required this.onEnterCode});

  final MobileScannerException error;
  final VoidCallback onEnterCode;

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    final unsupported = error.errorCode == MobileScannerErrorCode.unsupported;
    final (title, body) = denied
        ? (
            'Allow camera access',
            kIsWeb
                ? 'SurePesa needs your camera to scan QR codes. Allow it from the camera icon in your browser’s address bar, then try again.'
                : 'SurePesa needs your camera to scan QR codes. Allow it for SurePesa in your phone’s Settings, then try again.',
          )
        : unsupported
            ? ('No camera found', 'This device has no camera SurePesa can use. You can still pay by typing the merchant code.')
            : ('The camera did not start', 'Close other apps that may be using the camera and try again, or type the merchant code.');

    return ColoredBox(
      color: SpColors.nightDeep,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: SpColors.nightRaised, borderRadius: BorderRadius.circular(20)),
                child: Icon(denied ? Icons.no_photography_outlined : Icons.videocam_off_outlined, color: SpColors.tealLight, size: 30),
              ),
              const SizedBox(height: 18),
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(body, textAlign: TextAlign.center, style: const TextStyle(color: SpColors.onNightSoft, height: 1.45)),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: onEnterCode,
                icon: const Icon(Icons.keyboard_rounded),
                label: const Text('Enter a merchant code'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Darkens the camera picture around a rounded square and draws its corner brackets.
class _Viewfinder extends CustomPainter {
  _Viewfinder({required this.box});

  final double box;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(center: size.center(Offset.zero), width: box, height: box);
    final hole = RRect.fromRectAndRadius(rect, const Radius.circular(24));
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRRect(hole)),
      Paint()..color = const Color(0x99000000),
    );

    const arm = 28.0;
    final pen = Paint()
      ..color = SpColors.tealLight
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final r = hole.outerRect;
    for (final (corner, dx, dy) in [
      (r.topLeft, 1.0, 1.0),
      (r.topRight, -1.0, 1.0),
      (r.bottomLeft, 1.0, -1.0),
      (r.bottomRight, -1.0, -1.0),
    ]) {
      final path = Path()
        ..moveTo(corner.dx, corner.dy + dy * arm)
        ..lineTo(corner.dx, corner.dy + dy * 10)
        ..quadraticBezierTo(corner.dx, corner.dy, corner.dx + dx * 10, corner.dy)
        ..lineTo(corner.dx + dx * arm, corner.dy);
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_Viewfinder old) => old.box != box;
}
