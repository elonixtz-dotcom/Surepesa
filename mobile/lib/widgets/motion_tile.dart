import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

/// How a tile's icon answers a tap. Each one acts out what the action does: money flies off
/// for Send, drops in for Receive, a beam sweeps for Scan, the phone rings for PushBill.
enum TileMotion {
  /// A quick pop. The default.
  pop,

  /// Flies up and to the right, then returns (send, pay out).
  nudge,

  /// Slides in from the right (send along a line).
  dash,

  /// Drops in from the top right (receive).
  drop,

  /// Rises (add money, top up).
  rise,

  /// Sinks (withdraw).
  sink,

  /// A scan beam crosses the icon (QR, scan to pay).
  scan,

  /// A short ring (phone, airtime, PushBill).
  ring,

  /// One full turn (exchange, cross-border).
  spin,

  /// A small side-to-side shake (bills, receipts, shops).
  wiggle,
}

/// A quick-action tile that moves: it rises into place in a stagger, a light band crosses its
/// icon once, it lifts toward the pointer with a soft spotlight, sinks under a finger and
/// springs back, and its icon acts out the action before the next screen opens.
///
/// All motion stops under reduced motion; the tile then behaves like a plain button.
class MotionTile extends StatefulWidget {
  const MotionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.index = 0,
    this.motion = TileMotion.pop,
    this.card = true,
    this.dark = false,
    this.featured = false,
    this.chipSize = 42,
    this.labelSize = 11,
    this.maxLines = 2,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Position in its grid; sets the entrance delay.
  final int index;
  final TileMotion motion;

  /// Draws the white card behind the tile. Off for tiles that already sit inside a card.
  final bool card;

  /// For the dark hero: glass chip and light text.
  final bool dark;

  /// The brand-gradient chip, for the main action in a row.
  final bool featured;
  final double chipSize;
  final double labelSize;
  final int maxLines;

  @override
  State<MotionTile> createState() => _MotionTileState();
}

class _MotionTileState extends State<MotionTile> with TickerProviderStateMixin {
  // Entrance: rise and fade (0–0.55), then the light band across the chip (0.5–1).
  late final AnimationController _enter = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 90));
  late final AnimationController _hover = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  late final AnimationController _act = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));

  Offset? _spot; // pointer position, for the spotlight
  bool _still = false;
  bool _focused = false;
  bool _started = false;
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_started) return;
    _started = true;
    if (_still) {
      _enter.value = 1;
      return;
    }
    _delay = Timer(Duration(milliseconds: 60 * widget.index), () {
      if (mounted) _enter.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _enter.dispose();
    _press.dispose();
    _hover.dispose();
    _act.dispose();
    super.dispose();
  }

  void _down(Offset local) {
    setState(() => _spot = local);
    if (_still) return;
    _press.duration = const Duration(milliseconds: 90);
    _press.forward();
  }

  void _up() {
    if (_still) {
      _press.value = 0;
      return;
    }
    // Spring back past rest and settle, like a key released.
    _press.animateBack(0, duration: const Duration(milliseconds: 520), curve: Curves.elasticOut);
  }

  void _activate() {
    HapticFeedback.selectionClick();
    if (_still) {
      widget.onTap();
      return;
    }
    _act.forward(from: 0);
    // Let the icon start its move before the next screen covers it.
    Timer(const Duration(milliseconds: 150), () {
      if (mounted) widget.onTap();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => v ? _hover.forward() : _hover.reverse(),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _activate())},
        child: MouseRegion(
          onHover: (e) => setState(() => _spot = e.localPosition),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _down(d.localPosition),
            onTapUp: (_) => _up(),
            onTapCancel: _up,
            onTap: _activate,
            child: AnimatedBuilder(
              animation: Listenable.merge([_enter, _press, _hover, _act]),
              builder: (context, _) => _frame(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _frame() {
    final rise = Curves.easeOutCubic.transform((_enter.value / 0.55).clamp(0.0, 1.0));
    final shine = ((_enter.value - 0.5) / 0.5).clamp(0.0, 1.0);
    final hover = Curves.easeOut.transform(_hover.value);
    final press = _press.value; // overshoots below 0 while springing back
    final active = math.max(hover, press.clamp(0.0, 1.0));

    final dark = widget.dark;
    final glow = dark ? Colors.white : SpColors.teal;

    Widget tile = Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.card ? 8 : 2, vertical: widget.card ? 10 : 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          _chip(active: active, shine: shine),
          SizedBox(height: widget.card ? 8 : 6),
          Text(
            widget.label,
            textAlign: TextAlign.center,
            maxLines: widget.maxLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: widget.labelSize,
              fontWeight: widget.card ? FontWeight.w800 : FontWeight.w700,
              height: 1.2,
              color: dark ? const Color(0xD9FFFFFF) : Color.lerp(SpColors.ink, SpColors.tealDark, active * 0.6),
            ),
          ),
        ],
      ),
    );

    // The spotlight: a soft glow under the pointer or finger.
    final spot = _spot;
    final spotStrength = math.max(hover, press.clamp(0.0, 1.0));
    tile = Stack(
      fit: widget.card ? StackFit.expand : StackFit.loose,
      alignment: Alignment.center,
      children: [
        if (spot != null && spotStrength > 0)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(builder: (context, box) {
                final r = math.max(box.maxWidth, box.maxHeight) * 0.9;
                return CustomPaint(painter: _Spotlight(spot, r, glow.withValues(alpha: (dark ? 0.12 : 0.10) * spotStrength)));
              }),
            ),
          ),
        Center(child: tile),
      ],
    );

    if (widget.card) {
      tile = DecoratedBox(
        decoration: BoxDecoration(
          color: SpColors.surface,
          borderRadius: BorderRadius.circular(SpRadii.card),
          border: Border.all(
            color: _focused ? SpColors.teal : Color.lerp(Colors.transparent, SpColors.teal.withValues(alpha: 0.28), hover)!,
            width: _focused ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Color.lerp(const Color(0x0A1D140E), SpColors.teal.withValues(alpha: 0.18), hover)!,
              blurRadius: 10 + 14 * hover,
              offset: Offset(0, 3 + 7 * hover),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(SpRadii.card), child: tile),
      );
    } else if (_focused) {
      tile = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: dark ? SpColors.tealLight : SpColors.teal, width: 2),
        ),
        child: tile,
      );
    }

    final scale = (0.92 + 0.08 * rise) * (1 - 0.06 * press);
    return Opacity(
      opacity: rise,
      child: Transform.translate(
        offset: Offset(0, 16 * (1 - rise) - 3 * hover),
        child: Transform.scale(scale: scale, child: tile),
      ),
    );
  }

  Widget _chip({required double active, required double shine}) {
    final size = widget.chipSize;
    final dark = widget.dark;
    final t = _act.value;
    final bump = math.sin(math.pi * t); // 0 → 1 → 0
    final radius = BorderRadius.circular(size * (dark ? 0.36 : 0.32));

    // The resting chip: soft tint (light), glass (dark) or the brand gradient (featured).
    final base = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: widget.featured ? SpColors.brandGradient : null,
        color: widget.featured ? null : (dark ? SpColors.glass : SpColors.mint),
        borderRadius: radius,
        border: widget.featured || !dark ? null : Border.all(color: SpColors.glassBorder),
        boxShadow: widget.featured || active > 0
            ? [
                BoxShadow(
                  color: SpColors.teal.withValues(alpha: widget.featured ? 0.4 : 0.35 * active),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
    );

    final iconColor = widget.featured || dark ? Colors.white : Color.lerp(SpColors.tealDark, Colors.white, active)!;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // A ring spreading out from the chip on tap.
          if (t > 0 && t < 1)
            Transform.scale(
              scale: 1 + 0.7 * Curves.easeOut.transform(t),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: (dark ? SpColors.tealLight : SpColors.teal).withValues(alpha: 0.5 * (1 - t)), width: 1.5),
                ),
              ),
            ),
          Transform.scale(
            scale: 1 + 0.08 * active + (widget.motion == TileMotion.pop ? 0.22 * bump : 0.06 * bump),
            child: Stack(
              alignment: Alignment.center,
              children: [
                base,
                // On hover or press the light chip fills with the brand gradient.
                if (!widget.featured && !dark && active > 0)
                  Opacity(
                    opacity: active,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(gradient: SpColors.brandGradient, borderRadius: radius),
                    ),
                  ),
                ClipRRect(
                  borderRadius: radius,
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        _actingIcon(iconColor, size * (dark ? 0.4 : 0.5), t),
                        if (widget.motion == TileMotion.scan && t > 0 && t < 1) _scanBeam(size, t, iconColor),
                        if (shine > 0 && shine < 1) _shine(shine),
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

  /// The icon acting out its action. [t] runs 0 → 1 once per tap.
  Widget _actingIcon(Color color, double iconSize, double t) {
    final icon = Icon(widget.icon, color: color, size: iconSize);
    if (t == 0 || t == 1) return icon;
    final s = widget.chipSize;
    final bump = math.sin(math.pi * t);
    final decay = 1 - t;

    // Leaves one way and comes back from the other, so it reads as "sent".
    Offset through(Offset dir) {
      if (t < 0.45) return dir * (s * Curves.easeIn.transform(t / 0.45));
      return -dir * (s * (1 - Curves.easeOutBack.transform((t - 0.45) / 0.55)));
    }

    switch (widget.motion) {
      case TileMotion.nudge:
        return Transform.translate(offset: through(const Offset(0.7, -0.7)), child: icon);
      case TileMotion.dash:
        return Transform.translate(offset: through(const Offset(1, 0)), child: icon);
      case TileMotion.drop:
        return Transform.translate(offset: through(const Offset(-0.7, 0.7)), child: icon);
      case TileMotion.rise:
        return Transform.translate(offset: through(const Offset(0, -1)), child: icon);
      case TileMotion.sink:
        return Transform.translate(offset: through(const Offset(0, 1)), child: icon);
      case TileMotion.ring:
        return Transform.rotate(angle: math.sin(t * math.pi * 8) * 0.32 * decay, child: icon);
      case TileMotion.wiggle:
        return Transform.rotate(angle: math.sin(t * math.pi * 4) * 0.22 * decay, child: icon);
      case TileMotion.spin:
        return Transform.rotate(angle: Curves.easeInOutCubic.transform(t) * 2 * math.pi, child: icon);
      case TileMotion.scan:
        return Transform.scale(scale: 1 - 0.08 * bump, child: icon);
      case TileMotion.pop:
        return icon;
    }
  }

  Widget _scanBeam(double size, double t, Color color) {
    // Down and back up, like a scanner head.
    final y = math.sin(math.pi * t) * size * 0.8 - size * 0.4;
    return Transform.translate(
      offset: Offset(0, y),
      child: Container(
        width: size * 0.78,
        height: 2,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.8), blurRadius: 6)],
        ),
      ),
    );
  }

  Widget _shine(double v) => Positioned.fill(
        child: IgnorePointer(
          child: FractionalTranslation(
            translation: Offset(-1.3 + 2.6 * Curves.easeInOut.transform(v), 0),
            child: Transform.rotate(
              angle: math.pi / 7,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: 0.55),
                    Colors.white.withValues(alpha: 0),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Spotlight extends CustomPainter {
  _Spotlight(this.at, this.radius, this.color);

  final Offset at;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      at,
      radius,
      Paint()
        ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: at, radius: radius)),
    );
  }

  @override
  bool shouldRepaint(_Spotlight old) => old.at != at || old.radius != radius || old.color != color;
}
