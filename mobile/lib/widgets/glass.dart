import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Glass surfaces: frosted, translucent panels over a warm, softly lit backdrop.
///
/// Every page sits on [GlassBackdrop] (added by [GlassPageTransitions], so no screen has to
/// remember it), and cards, fields and sheets are [GlassPanel]s: a blur of what is behind,
/// a milky white fill, a bright hairline edge and a highlight across the top-left, like
/// light on frosted glass.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const RepaintBoundary(child: CustomPaint(painter: _Glow())),
        child,
      ],
    );
  }
}

/// A warm cream ground with three soft pools of light (ember, peach, amber) for the glass to
/// catch. Static: painted once per size.
class _Glow extends CustomPainter {
  const _Glow();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFCF6F1), Color(0xFFF7ECE3), Color(0xFFF9F1EA)],
        ).createShader(rect),
    );
    void pool(Offset c, double r, Color color) => canvas.drawCircle(
          c,
          r,
          Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: c, radius: r)),
        );
    final w = size.width;
    final h = size.height;
    pool(Offset(w * 0.92, h * 0.16), w * 0.75, const Color(0x66FF9A52)); // ember, top right
    pool(Offset(w * 0.02, h * 0.48), w * 0.70, const Color(0x40F7A08C)); // peach, left
    pool(Offset(w * 0.85, h * 0.88), w * 0.80, const Color(0x55FFC870)); // amber, bottom right
  }

  @override
  bool shouldRepaint(_Glow old) => false;
}

/// A frosted panel. [tint] is the milky fill; [dark] makes smoked glass for night surfaces.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = const BorderRadius.all(Radius.circular(SpRadii.card)),
    this.blur = 18,
    this.dark = false,
    this.shadow = true,
    this.opacity,
  });

  final Widget child;
  final BorderRadius radius;
  final double blur;
  final bool dark;
  final bool shadow;

  /// Fill strength; defaults to 0.58 (light) or 0.62 (dark).
  final double? opacity;

  @override
  Widget build(BuildContext context) {
    final fill = opacity ?? (dark ? 0.62 : 0.58);
    final base = dark ? SpColors.night : Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadow
            ? [
                BoxShadow(
                    color: (dark ? Colors.black : const Color(0xFF8A3A10)).withValues(alpha: dark ? 0.3 : 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 10)),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  base.withValues(alpha: (fill + 0.16).clamp(0, 1)),
                  base.withValues(alpha: fill),
                  base.withValues(alpha: (fill - 0.08).clamp(0, 1)),
                ],
                stops: const [0, 0.45, 1],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.14 : 0.85), width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Wraps every page route in the glass backdrop, then runs the usual platform transition.
/// Pages are transparent, so the backdrop is what makes each route opaque.
class GlassPageTransitions extends PageTransitionsBuilder {
  const GlassPageTransitions(this.inner);

  final PageTransitionsBuilder inner;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      inner.buildTransitions(route, context, animation, secondaryAnimation, GlassBackdrop(child: child));
}
