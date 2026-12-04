import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme.dart';
import '../../services/api_client.dart';
import '../../state/app_state.dart';
import '../../state/kyc_models.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';

/// Step 3: a live selfie, checked for liveness and matched to the NIDA photo.
///
/// Each capture opens a short server session first; the upload must quote it, so an old
/// photo cannot be sent later.
class SelfieScreen extends StatefulWidget {
  const SelfieScreen({super.key, required this.submissionId, required this.attemptsLeft, this.intro});

  final String submissionId;
  final int attemptsLeft;
  final String? intro;

  @override
  State<SelfieScreen> createState() => _SelfieScreenState();
}

enum _Phase { ready, preview, uploading, done }

class _SelfieScreenState extends State<SelfieScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))
    ..repeat(reverse: true);
  _Phase _phase = _Phase.ready;
  Uint8List? _bytes;
  String _mime = 'image/jpeg';
  String? _nonce;
  String? _message;
  late int _attemptsLeft = widget.attemptsLeft;
  SelfieResult? _result;

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    setState(() => _message = null);
    try {
      final kyc = AppScope.read(context).kyc;
      _nonce = await kyc.startSelfieSession(widget.submissionId);
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 1280,
        imageQuality: 90,
      );
      if (photo == null || !mounted) return;
      final bytes = await photo.readAsBytes();
      setState(() {
        _bytes = bytes;
        _mime = photo.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
        _phase = _Phase.preview;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _upload() async {
    setState(() => _phase = _Phase.uploading);
    try {
      final result = await AppScope.read(context).kyc.uploadSelfie(widget.submissionId, _nonce!, _bytes!, _mime);
      if (!mounted) return;
      if (result.outcome == 'RETRY') {
        setState(() {
          _attemptsLeft = result.attemptsLeft ?? 0;
          _message = result.message;
          _bytes = null;
          _phase = _Phase.ready;
        });
        return;
      }
      await AppScope.read(context).refresh().catchError((_) {});
      if (mounted) setState(() => (_result = result, _phase = _Phase.done));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _message = e.code == 'LIVENESS_SESSION_EXPIRED' ? 'That took a little long. Take the selfie again.' : e.message;
        _bytes = null;
        _phase = _Phase.ready;
      });
    } catch (e) {
      if (mounted) setState(() => (_message = e.toString(), _phase = _Phase.preview));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.done) return _Outcome(result: _result!);
    final busy = _phase == _Phase.uploading;
    return PayScaffold(
      title: 'Selfie check',
      bottom: _phase == _Phase.ready
          ? FilledButton.icon(icon: const Icon(Icons.photo_camera_front_rounded), onPressed: _capture, label: const Text('Open camera'))
          : Row(children: [
              Expanded(
                child: OutlinedButton(onPressed: busy ? null : () => setState(() => (_bytes = null, _phase = _Phase.ready)), child: const Text('Retake')),
              ),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: BusyButton(label: 'Use this photo', busy: busy, onPressed: _upload)),
            ]),
      children: [
        const Text('Step 3 of 3', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: SpColors.teal, letterSpacing: 0.4)),
        const SizedBox(height: 6),
        Text(
          _phase == _Phase.ready ? 'Look straight at the camera' : 'Is your whole face clear?',
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.2),
        ),
        if (widget.intro != null && _phase == _Phase.ready && _message == null) ...[
          const SizedBox(height: 8),
          Text(widget.intro!, style: const TextStyle(fontSize: 14, color: SpColors.ink2, height: 1.45)),
        ],
        const SizedBox(height: 24),
        Center(child: _FaceFrame(glow: _glow, bytes: _bytes, busy: busy)),
        const SizedBox(height: 24),
        if (_message != null) ...[
          InfoNotice(icon: Icons.refresh_rounded, tone: PillTone.warning, text: _message!),
          const SizedBox(height: 8),
          Text('$_attemptsLeft attempt${_attemptsLeft == 1 ? '' : 's'} left before a SurePesa officer checks it for you.',
              style: const TextStyle(fontSize: 12.5, color: SpColors.inkMuted)),
          const SizedBox(height: 12),
        ],
        const _Tip(icon: Icons.wb_sunny_outlined, text: 'Good light on your face, nothing bright behind you'),
        const _Tip(icon: Icons.phone_android_rounded, text: 'Phone at eye level, face inside the circle'),
        const _Tip(icon: Icons.face_rounded, text: 'No sunglasses, hat or mask'),
      ],
    );
  }
}

/// Circular frame with a slow breathing glow; shows the photo once taken.
class _FaceFrame extends StatelessWidget {
  const _FaceFrame({required this.glow, required this.bytes, required this.busy});

  final Animation<double> glow;
  final Uint8List? bytes;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    const size = 232.0;
    return AnimatedBuilder(
      animation: glow,
      builder: (context, child) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: SpColors.teal, width: 3),
          boxShadow: [
            BoxShadow(
              color: SpColors.teal.withValues(alpha: 0.18 + 0.22 * glow.value),
              blurRadius: 24 + 20 * glow.value,
              spreadRadius: 2 + 6 * glow.value,
            ),
          ],
        ),
        child: child,
      ),
      child: ClipOval(
        child: Stack(fit: StackFit.expand, children: [
          if (bytes != null)
            Image.memory(bytes!, fit: BoxFit.cover)
          else
            Container(
              color: SpColors.mint,
              child: const Icon(Icons.face_6_rounded, size: 110, color: SpColors.tealLight),
            ),
          if (busy)
            Container(
              color: Colors.black38,
              alignment: Alignment.center,
              child: const Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(color: Colors.white),
                SizedBox(height: 10),
                Text('Checking…', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          IconChip(icon: icon),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
        ]),
      );
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.result});

  final SelfieResult result;

  @override
  Widget build(BuildContext context) {
    final approved = result.outcome == 'APPROVED';
    return Scaffold(
      body: GradientBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Spacer(),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 520),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.scale(scale: v, child: child),
                child: Container(
                  width: 96,
                  height: 96,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: approved ? SpColors.positive : SpColors.warningSoft,
                  ),
                  child: Icon(approved ? Icons.verified_rounded : Icons.hourglass_top_rounded,
                      size: 48, color: approved ? Colors.white : SpColors.warning),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                approved ? 'You are fully verified' : 'Almost there',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.6),
              ),
              const SizedBox(height: 10),
              Text(
                approved
                    ? 'Your NIDA details and selfie matched. You can now send up to TZS 10,000,000 a day.'
                    : result.message ?? 'A SurePesa officer will finish checking your details, usually within one working day.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: SpColors.ink2, height: 1.5),
              ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
            ]),
          ),
        ),
      ),
    );
  }
}
