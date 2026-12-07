import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The terminal's look, shared with the SurePesa app and merchant portal: SURECOM red and
/// orange for the brand, warm night surfaces with a horizon glow, and small, quick motion.
const surecomRed = Color(0xFFEC2434);
const surecomOrange = Color(0xFFF28220);
const night = Color(0xFF0F0703);
const nightRaised = Color(0xFF241209);
const dusk = Color(0xFFFF7A33);
const duskHot = Color(0xFFFFB27A);
const duskPale = Color(0xFFFFE2C9);

bool reduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// Endless ambient loops (the drifting glow, the live dot). Widget tests turn these off,
/// because a loop that never ends never lets the test settle.
bool ambientMotion = true;

bool loopMotion(BuildContext context) =>
    ambientMotion && !reduceMotion(context);

/// The SurePesa mark: a red U-shield with an orange tick cutting through it. Same shapes as
/// tools/brand/make_logo.py.
class SurePesaMark extends StatelessWidget {
  const SurePesaMark({super.key, this.size = 34});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: const CustomPaint(painter: _MarkPainter()),
      );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  static final Path _shield = Path()
    ..moveTo(16, 12)
    ..lineTo(39, 12)
    ..lineTo(39, 54)
    ..arcToPoint(
      const Offset(61, 54),
      radius: const Radius.circular(11),
      clockwise: false,
    )
    ..lineTo(61, 12)
    ..lineTo(84, 12)
    ..lineTo(84, 54)
    ..arcToPoint(const Offset(16, 54), radius: const Radius.circular(34))
    ..close();

  static final Path _tick = Path()
    ..moveTo(19, 47)
    ..lineTo(27, 41)
    ..lineTo(46, 62)
    ..lineTo(86, 3)
    ..lineTo(94, 9)
    ..lineTo(47, 80)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    canvas.saveLayer(const Rect.fromLTWH(0, 0, 100, 100), Paint());
    canvas.drawPath(_shield, Paint()..color = surecomRed);
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..strokeWidth = 6.4
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_tick, cut..style = PaintingStyle.fill);
    canvas.drawPath(_tick, cut..style = PaintingStyle.stroke);
    canvas.restore();
    canvas.drawPath(_tick, Paint()..color = surecomOrange);
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}

/// The page backdrop. Light: warm ground with two slow drifting glows. Dark: night with a
/// horizon sun rising from the bottom edge, like the merchant portal.
class AuroraCanvas extends StatefulWidget {
  const AuroraCanvas(
      {super.key, required this.child, this.dark = false, this.fill = true});
  final Widget child;
  final bool dark;

  /// True for a page backdrop; false to wrap a card's content.
  final bool fill;

  @override
  State<AuroraCanvas> createState() => _AuroraCanvasState();
}

class _AuroraCanvasState extends State<AuroraCanvas>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!loopMotion(context)) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: widget.dark
                ? const [night, Color(0xFF1A0B05), Color(0xFF2A1208)]
                : const [
                    Color(0xFFFBF7F3),
                    Color(0xFFFFF4EC),
                    Color(0xFFFBF1E8)
                  ],
          ),
        ),
        child: Stack(
          fit: widget.fill ? StackFit.expand : StackFit.loose,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _drift,
                    builder: (context, _) => CustomPaint(
                      painter: _GlowPainter(_drift.value, widget.dark),
                    ),
                  ),
                ),
              ),
            ),
            widget.child,
          ],
        ),
      );
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.t, this.dark);
  final double t;
  final bool dark;

  void _blob(Canvas canvas, Offset c, double r, Color color) {
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * 2 * math.pi;
    final w = size.width, h = size.height;
    if (dark) {
      // The horizon sun, breathing slowly.
      final breathe = .92 + .08 * math.sin(a);
      _blob(
        canvas,
        Offset(w / 2, h + w * .18),
        w * .95 * breathe,
        dusk.withValues(alpha: .42),
      );
      _blob(
        canvas,
        Offset(w / 2, h + w * .05),
        w * .5,
        duskHot.withValues(alpha: .35),
      );
      canvas.drawLine(
        Offset(0, h - 1),
        Offset(w, h - 1),
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              duskHot.withValues(alpha: .7),
              Colors.transparent,
            ],
          ).createShader(Rect.fromLTWH(0, h - 2, w, 2))
          ..strokeWidth = 1.5,
      );
      _blob(
        canvas,
        Offset(w * (.2 + .06 * math.cos(a)), h * .12),
        w * .5,
        surecomRed.withValues(alpha: .12),
      );
    } else {
      _blob(
        canvas,
        Offset(w * (.85 + .08 * math.cos(a)), h * (.06 + .04 * math.sin(a))),
        w * .7,
        duskPale.withValues(alpha: .9),
      );
      _blob(
        canvas,
        Offset(w * (.1 + .08 * math.sin(a)), h * (.92 + .03 * math.cos(a))),
        w * .65,
        const Color(0xFFFFD6C2).withValues(alpha: .6),
      );
    }
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.t != t || old.dark != dark;
}

/// A keypad key that dips when pressed and springs back, with a warm flash.
class PressKey extends StatefulWidget {
  const PressKey({
    super.key,
    required this.child,
    required this.onTap,
    this.color = Colors.white,
    this.pressedColor,
    this.radius = 16,
    this.semanticLabel,
  });
  final Widget child;
  final VoidCallback? onTap;
  final Color color;
  final Color? pressedColor;
  final double radius;
  final String? semanticLabel;

  @override
  State<PressKey> createState() => _PressKeyState();
}

class _PressKeyState extends State<PressKey> {
  bool _down = false;

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      child: GestureDetector(
        onTapDown: widget.onTap == null ? null : (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down && !still ? .92 : 1,
          duration: Duration(milliseconds: _down ? 70 : 260),
          curve: _down ? Curves.easeOut : Curves.elasticOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              color:
                  _down ? (widget.pressedColor ?? widget.color) : widget.color,
              borderRadius: BorderRadius.circular(widget.radius),
            ),
            alignment: Alignment.center,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Fades and lifts its child in once, after [delay]: used to stagger a screen's sections.
class Reveal extends StatelessWidget {
  const Reveal({super.key, required this.child, this.index = 0});
  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + index * 70),
      curve: Interval(math.min(.6, index * .12), 1, curve: Curves.easeOutCubic),
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - v)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// The amount: each change slides up into place with a slight settle, the old value lifting
/// away. The text stays whole, so it reads as one value.
class RollingText extends StatelessWidget {
  const RollingText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: reduceMotion(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.centerLeft,
          children: [...previous, if (current != null) current],
        ),
        transitionBuilder: (child, anim) {
          final incoming = child.key == ValueKey(text);
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween(
                begin: Offset(0, incoming ? .35 : -.35),
                end: Offset.zero,
              ).animate(anim),
              child: child,
            ),
          );
        },
        child: Text(text, key: ValueKey(text), style: style),
      );
}

/// Grows a result icon in with a little overshoot.
class PopIn extends StatelessWidget {
  const PopIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.elasticOut,
      builder: (context, v, child) =>
          Transform.scale(scale: .4 + .6 * v, child: child),
      child: child,
    );
  }
}
