import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// The opening moment: on the espresso night ground, a warm glow blooms, the SurePesa mark
/// settles into place, the name rises in beside it and the SureCom line follows.
///
/// It plays once per cold start and lasts about two seconds. With reduced motion the logo
/// simply appears. [onFinished] fires when the sequence is done; the app keeps showing this
/// screen (with a quiet loader) until the session is also ready, so the logo never flickers.
class IntroSplash extends StatefulWidget {
  const IntroSplash({super.key, this.onFinished, this.loading = false});

  final VoidCallback? onFinished;

  /// Shows a small loader under the logo once the intro has finished but the app is still
  /// getting ready (slow network on first launch).
  final bool loading;

  @override
  State<IntroSplash> createState() => _IntroSplashState();
}

class _IntroSplashState extends State<IntroSplash> with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 2000);

  late final AnimationController _c = AnimationController(vsync: this, duration: _length);
  bool _started = false;

  // Each element moves inside its own slice of the timeline, so the reveal reads as a sequence.
  late final Animation<double> _glow = CurvedAnimation(parent: _c, curve: const Interval(0, 0.55, curve: Curves.easeOutCubic));
  late final Animation<double> _mark = CurvedAnimation(parent: _c, curve: const Interval(0.08, 0.5, curve: Curves.easeOutBack));
  late final Animation<double> _sweep = CurvedAnimation(parent: _c, curve: const Interval(0.38, 0.72, curve: Curves.easeInOutCubic));
  late final Animation<double> _name = CurvedAnimation(parent: _c, curve: const Interval(0.3, 0.68, curve: Curves.easeOutCubic));
  late final Animation<double> _byline = CurvedAnimation(parent: _c, curve: const Interval(0.55, 0.85, curve: Curves.easeOut));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onFinished?.call());
      return;
    }
    _c.forward().whenComplete(() {
      if (mounted) widget.onFinished?.call();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SpColors.nightDeep,
      body: Semantics(
        label: 'SurePesa, by SureCom',
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              // The warm bloom behind the mark.
              Center(
                child: Opacity(
                  opacity: _glow.value,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * _glow.value,
                    child: Container(
                      width: 420,
                      height: 420,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(colors: [
                          SpColors.teal.withValues(alpha: 0.42),
                          SpColors.tealDark.withValues(alpha: 0.12),
                          Colors.transparent,
                        ], stops: const [0, 0.45, 1]),
                      ),
                    ),
                  ),
                ),
              ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Mark(scale: _mark.value, sweep: _sweep.value),
                    const SizedBox(height: 22),
                    Opacity(
                      opacity: _name.value,
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - _name.value)),
                        child: const Text(
                          'SurePesa',
                          style: TextStyle(color: SpColors.onNight, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.6),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Opacity(
                      opacity: _byline.value,
                      child: const Text(
                        'BY SURECOM',
                        style: TextStyle(color: SpColors.onNightSoft, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 3.2),
                      ),
                    ),
                    const SizedBox(height: 36),
                    SizedBox(
                      height: 18,
                      child: AnimatedOpacity(
                        opacity: widget.loading ? 1 : 0,
                        duration: const Duration(milliseconds: 300),
                        child: const SizedBox(
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: SpColors.tealLight),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The "S" monogram tile. It grows in with a slight overshoot, then a band of light crosses it once.
class _Mark extends StatelessWidget {
  const _Mark({required this.scale, required this.sweep});

  final double scale;
  final double sweep;

  @override
  Widget build(BuildContext context) {
    const size = 84.0;
    return Opacity(
      opacity: scale.clamp(0, 1),
      child: Transform.scale(
        scale: 0.55 + 0.45 * scale,
        child: Transform.rotate(
          angle: (1 - scale.clamp(0, 1)) * -math.pi / 14,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: SpColors.brandGradient,
              borderRadius: BorderRadius.circular(size * 0.3),
              boxShadow: [
                BoxShadow(color: SpColors.teal.withValues(alpha: 0.45 * scale.clamp(0, 1)), blurRadius: 40, offset: const Offset(0, 14)),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Text('S', style: TextStyle(color: Colors.white, fontSize: 50, fontWeight: FontWeight.w800, height: 1)),
                if (sweep > 0 && sweep < 1)
                  Positioned.fill(
                    child: FractionalTranslation(
                      translation: Offset(-1.2 + 2.4 * sweep, 0),
                      child: Transform.rotate(
                        angle: math.pi / 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              Colors.white.withValues(alpha: 0),
                              Colors.white.withValues(alpha: 0.38),
                              Colors.white.withValues(alpha: 0),
                            ]),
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
    );
  }
}
