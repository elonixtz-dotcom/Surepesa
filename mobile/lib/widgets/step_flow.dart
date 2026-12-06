import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import 'glass.dart';

/// Step-by-step flows, the way USSD feels: one question per screen, a short visible process
/// between steps, and a clear moment when the request is on its way.

/// "Step 2 of 4" with a segmented bar that fills as the customer moves on.
class StepProgress extends StatelessWidget {
  const StepProgress({super.key, required this.current, required this.total, this.label});

  final int current; // 0-based
  final int total;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < total; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: i <= current ? 1 : 0),
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, _) => Container(
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: SpColors.border.withValues(alpha: 0.6),
                    ),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: v,
                      child: Container(
                        decoration: BoxDecoration(gradient: SpColors.brandGradient, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${(current + 1).toString().padLeft(2, '0')} · ${label ?? 'Step ${current + 1} of $total'}',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SpColors.inkMuted, letterSpacing: 0.3),
        ),
      ],
    );
  }
}

/// Slides each step in from the side it comes from: forward from the right, back from the left.
class StepSwitcher extends StatelessWidget {
  const StepSwitcher({super.key, required this.step, required this.forward, required this.child});

  final int step;
  final bool forward;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 340),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, if (current != null) current]),
      transitionBuilder: (child, animation) {
        final incoming = child.key == ValueKey(step);
        final dx = (incoming == forward) ? 0.18 : -0.18;
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(animation), child: child),
        );
      },
      child: KeyedSubtree(key: ValueKey(step), child: child),
    );
  }
}

/// Raised when a step's process runs past its timeout.
class StepTimeout implements Exception {
  @override
  String toString() => 'This is taking longer than expected. Check your connection and try again.';
}

/// Runs [task] behind a processing card: an animated ring around [icon], a title and a line
/// on what is being checked. It stays up at least [minimum] (so a fast answer still reads as
/// a deliberate step) and gives up after [timeout]. On success the ring closes into a tick.
///
/// [live] is for requests that wait on another person: concentric pulses and a "Live session"
/// badge. Returns the task's result; rethrows its error (or [StepTimeout]) after closing.
Future<T> runStepProcess<T>(
  BuildContext context, {
  required String title,
  required String subtitle,
  required Future<T> Function() task,
  IconData icon = Icons.bolt_rounded,
  bool live = false,
  Duration minimum = const Duration(milliseconds: 2600),
  Duration timeout = const Duration(seconds: 25),
}) async {
  final done = ValueNotifier<bool>(false);
  final navigator = Navigator.of(context);
  var open = true;
  unawaited(showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x661D140E),
    transitionDuration: const Duration(milliseconds: 260),
    transitionBuilder: (context, a, _, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)), child: child),
    ),
    pageBuilder: (_, __, ___) => PopScope(
      canPop: false,
      child: _ProcessCard(title: title, subtitle: subtitle, icon: icon, live: live, done: done),
    ),
  ).whenComplete(() => open = false));

  void close() {
    if (open) navigator.pop();
  }

  try {
    final results = await Future.wait<Object?>([
      task().timeout(timeout, onTimeout: () => throw StepTimeout()),
      Future<void>.delayed(minimum),
    ]);
    done.value = true;
    HapticFeedback.lightImpact();
    await Future<void>.delayed(const Duration(milliseconds: 650));
    close();
    return results.first as T;
  } catch (e) {
    close();
    rethrow;
  } finally {
    // Let the dialog finish closing before the notifier goes.
    Future<void>.delayed(const Duration(milliseconds: 400), done.dispose);
  }
}

class _ProcessCard extends StatefulWidget {
  const _ProcessCard({required this.title, required this.subtitle, required this.icon, required this.live, required this.done});

  final String title;
  final String subtitle;
  final IconData icon;
  final bool live;
  final ValueNotifier<bool> done;

  @override
  State<_ProcessCard> createState() => _ProcessCardState();
}

class _ProcessCardState extends State<_ProcessCard> with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
  late final AnimationController _close = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void initState() {
    super.initState();
    widget.done.addListener(_finish);
  }

  void _finish() {
    if (widget.done.value) _close.forward();
  }

  @override
  void dispose() {
    widget.done.removeListener(_finish);
    _spin.dispose();
    _close.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: GlassPanel(
            radius: BorderRadius.circular(SpRadii.hero),
            opacity: 0.78,
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                child: AnimatedBuilder(
                  animation: Listenable.merge([_spin, _close]),
                  builder: (context, _) {
                    final closed = Curves.easeOutBack.transform(_close.value);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 104,
                          height: 104,
                          child: CustomPaint(
                            painter: _Ring(spin: still ? 0.2 : _spin.value, closed: _close.value, live: widget.live && !still),
                            child: Center(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: _close.value > 0.3
                                    ? Transform.scale(
                                        key: const ValueKey('tick'),
                                        scale: 0.6 + 0.4 * closed,
                                        child: const Icon(Icons.check_rounded, color: SpColors.positive, size: 44),
                                      )
                                    : Icon(widget.icon, key: const ValueKey('icon'), color: SpColors.teal, size: 40),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.2),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _close.value > 0.3 ? 'Done' : widget.subtitle,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13, color: SpColors.ink2, height: 1.35),
                        ),
                        if (widget.live) ...[
                          const SizedBox(height: 12),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: SpColors.positive.withValues(alpha: 0.55 + 0.45 * math.sin(_spin.value * math.pi).abs()),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text('Live session',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SpColors.positive)),
                            ],
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The processing ring: a faint track, a turning arc that grows and shrinks, and when done
/// a full green circle. Live sessions add pulses spreading outward.
class _Ring extends CustomPainter {
  _Ring({required this.spin, required this.closed, required this.live});

  final double spin;
  final double closed;
  final bool live;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 6;
    if (live && closed == 0) {
      for (var i = 0; i < 2; i++) {
        final t = (spin + i / 2) % 1;
        canvas.drawCircle(
          c,
          r * (0.75 + 0.5 * t),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = SpColors.teal.withValues(alpha: 0.35 * (1 - t)),
        );
      }
    }
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = SpColors.teal.withValues(alpha: 0.12),
    );
    canvas.drawCircle(c, r - 8, Paint()..color = SpColors.mint.withValues(alpha: 0.9));
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    if (closed > 0) {
      arc.color = Color.lerp(SpColors.teal, SpColors.positive, closed)!;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, 2 * math.pi * Curves.easeOut.transform(closed), false, arc);
    } else {
      arc.shader = SweepGradient(
        colors: [SpColors.teal.withValues(alpha: 0), SpColors.teal, const Color(0xFFF59E0B)],
        transform: GradientRotation(spin * 2 * math.pi),
      ).createShader(Rect.fromCircle(center: c, radius: r));
      final sweep = math.pi * (0.55 + 0.45 * math.sin(spin * 2 * math.pi).abs());
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), spin * 2 * math.pi, sweep, false, arc);
    }
  }

  @override
  bool shouldRepaint(_Ring old) => old.spin != spin || old.closed != closed || old.live != live;
}

/// A big amount read-out for a step: "TZS 25,000", growing as digits arrive.
class StepAmount extends StatelessWidget {
  const StepAmount({super.key, required this.digits, this.color = SpColors.ink});

  final String digits;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final whole = digits.isEmpty ? '0' : _group(digits);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text('TZS ', style: moneyStyle(size: 18, color: SpColors.inkMuted)),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a), child: child),
            ),
            child: Text(whole, key: ValueKey(whole), style: moneyStyle(size: 46, color: digits.isEmpty ? SpColors.inkMuted : color)),
          ),
        ],
      ),
    );
  }

  static String _group(String d) {
    final b = StringBuffer();
    for (var i = 0; i < d.length; i++) {
      if (i > 0 && (d.length - i) % 3 == 0) b.write(',');
      b.write(d[i]);
    }
    return b.toString();
  }
}
