import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// A stage for the virtual card: dusk over warm water. The card floats above a horizon glow,
/// framed by a thin halo, with its reflection and slow ripples on the water below. Drag or
/// hover to tilt it in 3D; the light on its surface follows the tilt.
///
/// Motion is calm (a 6 s float, 5 s ripples) and stops entirely under reduced motion.
class CardStage extends StatefulWidget {
  const CardStage({super.key, required this.child, this.muted = false, this.glow = SpColors.teal});

  /// The card itself (VirtualCardFace).
  final Widget child;

  /// Closed or failed cards: no glow, no float.
  final bool muted;

  /// The card's own colour, for the shadow it casts.
  final Color glow;

  @override
  State<CardStage> createState() => _CardStageState();
}

class _CardStageState extends State<CardStage> with TickerProviderStateMixin {
  late final AnimationController _float = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  late final AnimationController _ripple = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));

  Offset _tilt = Offset.zero; // -1..1 on each axis
  Offset _from = Offset.zero;
  bool _still = false;

  static const _maxTilt = 0.22; // radians, about 12 degrees

  @override
  void initState() {
    super.initState();
    _settle.addListener(() {
      final t = Curves.elasticOut.transform(_settle.value);
      setState(() => _tilt = Offset.lerp(_from, Offset.zero, t)!);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || widget.muted;
    if (_still) {
      _float.stop();
      _ripple.stop();
    } else {
      if (!_float.isAnimating) _float.repeat();
      if (!_ripple.isAnimating) _ripple.repeat();
    }
  }

  @override
  void dispose() {
    _float.dispose();
    _ripple.dispose();
    _settle.dispose();
    super.dispose();
  }

  void _aim(Offset local, Size size) {
    if (_still) return;
    _settle.stop();
    final x = ((local.dx / size.width) * 2 - 1).clamp(-1.0, 1.0);
    final y = ((local.dy / size.height) * 2 - 1).clamp(-1.0, 1.0);
    setState(() => _tilt = Offset(x, y));
  }

  void _release() {
    if (_still || _tilt == Offset.zero) return;
    _from = _tilt;
    _settle.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      final cardWidth = math.min(width - 48, 340.0);
      final cardHeight = cardWidth / 1.586;
      final height = cardHeight + 150;
      final size = Size(width, height);

      return MouseRegion(
        onHover: (e) => _aim(e.localPosition, size),
        onExit: (_) => _release(),
        // Raw pointer events, not a drag gesture: the card tilts under a finger without
        // taking the scroll away from the page.
        child: Listener(
          onPointerDown: (e) => _aim(e.localPosition, size),
          onPointerMove: (e) => _aim(e.localPosition, size),
          onPointerUp: (_) => _release(),
          onPointerCancel: (_) => _release(),
          child: SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(SpRadii.hero),
              child: AnimatedBuilder(
                animation: Listenable.merge([_float, _ripple]),
                builder: (context, _) {
                  final bob = _still ? 0.0 : math.sin(_float.value * 2 * math.pi) * 6;
                  final horizon = cardHeight * 0.5 + 54; // where sky meets water
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                          child: CustomPaint(painter: _Scene(horizon: horizon, ripple: _ripple.value, muted: widget.muted, still: _still))),
                      // The halo ring, centred on the card.
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 34 + cardHeight / 2 - cardHeight * 0.78,
                        child: Center(
                          child: Container(
                            width: cardHeight * 1.56,
                            height: cardHeight * 1.56,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white.withValues(alpha: widget.muted ? 0.08 : 0.22), width: 1.2),
                            ),
                          ),
                        ),
                      ),
                      // Reflection: the card, flipped and fading into the water.
                      Positioned(
                        left: (width - cardWidth) / 2,
                        top: 34 + cardHeight + 18 - bob * 0.6,
                        width: cardWidth,
                        height: cardHeight,
                        child: IgnorePointer(
                          child: Opacity(
                            opacity: widget.muted ? 0.12 : 0.28,
                            child: ShaderMask(
                              shaderCallback: (r) => const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.white, Colors.transparent],
                                stops: [0, 0.55],
                              ).createShader(r),
                              blendMode: BlendMode.dstIn,
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.diagonal3Values(1, -1, 1),
                                child: ExcludeSemantics(child: widget.child),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // The card, floating and tilting.
                      Positioned(
                        left: (width - cardWidth) / 2,
                        top: 34 + bob,
                        width: cardWidth,
                        height: cardHeight,
                        child: Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, 0.0012)
                            ..rotateX(-_tilt.dy * _maxTilt)
                            ..rotateY(_tilt.dx * _maxTilt),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: (widget.muted ? Colors.black : widget.glow).withValues(alpha: widget.muted ? 0.3 : 0.38),
                                  blurRadius: 36,
                                  offset: Offset(_tilt.dx * -10, 22 + _tilt.dy * -6),
                                ),
                              ],
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                widget.child,
                                // Light on the surface, sliding opposite the tilt like a real gloss.
                                IgnorePointer(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(20),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment(-1.2 - _tilt.dx * 0.8, -1 - _tilt.dy * 0.8),
                                          end: Alignment(1.2 - _tilt.dx * 0.8, 1 - _tilt.dy * 0.8),
                                          colors: [
                                            Colors.white.withValues(alpha: 0),
                                            Colors.white.withValues(alpha: 0.16 + 0.1 * _tilt.distance.clamp(0, 1)),
                                            Colors.white.withValues(alpha: 0),
                                          ],
                                          stops: const [0.3, 0.48, 0.66],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Sky, horizon glow, water and the ripples spreading under the card.
class _Scene extends CustomPainter {
  _Scene({required this.horizon, required this.ripple, required this.muted, required this.still});

  final double horizon;
  final double ripple;
  final bool muted;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Sky: espresso night warming toward the horizon.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, horizon),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: muted ? const [Color(0xFF1A1714), Color(0xFF2B2622)] : const [SpColors.nightDeep, Color(0xFF3A160A), Color(0xFFB8400F)],
          stops: muted ? null : const [0, 0.62, 1],
        ).createShader(Rect.fromLTWH(0, 0, size.width, horizon)),
    );
    // Water: dark, catching the horizon's colour at its edge.
    canvas.drawRect(
      Rect.fromLTWH(0, horizon, size.width, size.height - horizon),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: muted ? const [Color(0xFF221E1B), Color(0xFF141210)] : const [Color(0xFF5A1E08), Color(0xFF1A0A04), SpColors.nightDeep],
          stops: muted ? null : const [0, 0.45, 1],
        ).createShader(Rect.fromLTWH(0, horizon, size.width, size.height - horizon)),
    );
    if (muted) return;

    // The sun's glow sitting on the horizon behind the card.
    canvas.drawCircle(
      Offset(size.width / 2, horizon),
      size.width * 0.42,
      Paint()
        ..shader = RadialGradient(colors: [
          const Color(0xFFFF8A3D).withValues(alpha: 0.55),
          SpColors.teal.withValues(alpha: 0.18),
          Colors.transparent,
        ], stops: const [
          0,
          0.4,
          1
        ]).createShader(Rect.fromCircle(center: Offset(size.width / 2, horizon), radius: size.width * 0.42)),
    );
    // A bright line where sky meets water.
    canvas.drawRect(
      Rect.fromLTWH(0, horizon - 0.75, size.width, 1.5),
      Paint()
        ..shader = LinearGradient(colors: [
          Colors.transparent,
          const Color(0xFFFFC59A).withValues(alpha: 0.7),
          Colors.transparent,
        ]).createShader(rect),
    );

    // Ripples: ellipses spreading out under the card, fading as they grow.
    final center = Offset(size.width / 2, horizon + (size.height - horizon) * 0.42);
    for (var i = 0; i < 3; i++) {
      final t = still ? (i + 1) / 4 : (ripple + i / 3) % 1;
      final w = size.width * (0.18 + 0.62 * t);
      canvas.drawOval(
        Rect.fromCenter(center: center, width: w, height: w * 0.16),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const Color(0xFFFFB27A).withValues(alpha: 0.32 * (1 - t)),
      );
    }
  }

  @override
  bool shouldRepaint(_Scene old) => old.ripple != ripple || old.horizon != horizon || old.muted != muted;
}
