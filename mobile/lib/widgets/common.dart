import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'glass.dart';

/// The glass backdrop, for screens that are not page routes of their own.
class GradientBackground extends StatelessWidget {
  const GradientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GlassBackdrop(child: child);
}

/// SURECOM's red and orange, used by the SurePesa mark and wordmark.
const surecomRed = Color(0xFFEC2434);
const surecomOrange = Color(0xFFF28220);

/// The SurePesa mark, drawn in the SURECOM style: a red U-shield with an orange tick cutting
/// through it. The same shapes are in tools/brand/make_logo.py, which makes the icons.
class SurePesaMark extends StatelessWidget {
  const SurePesaMark({super.key, this.size = 36, this.tick = 1});

  final double size;

  /// How much of the tick is drawn, left to right (0 to 1), for the splash animation.
  final double tick;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size, child: CustomPaint(painter: _MarkPainter(tick)));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.tick);

  final double tick;

  static final Path _shield = Path()
    ..moveTo(16, 12)
    ..lineTo(39, 12)
    ..lineTo(39, 54)
    ..arcToPoint(const Offset(61, 54), radius: const Radius.circular(11), clockwise: false)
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
    // The shield, with a thin gap cut around the tick.
    canvas.saveLayer(const Rect.fromLTWH(0, 0, 100, 100), Paint());
    canvas.drawPath(_shield, Paint()..color = surecomRed);
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..strokeWidth = 6.4
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_tick, cut..style = PaintingStyle.fill);
    canvas.drawPath(_tick, cut..style = PaintingStyle.stroke);
    canvas.restore();
    if (tick <= 0) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, 18 + 78 * tick.clamp(0, 1), 100));
    canvas.drawPath(_tick, Paint()..color = surecomOrange);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.tick != tick;
}

/// The SurePesa logo: the mark and the name, "Sure" in SURECOM red and "Pesa" in orange.
class SurePesaLogo extends StatelessWidget {
  const SurePesaLogo({super.key, this.size = 26, this.onDark = false});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: size * 0.78, fontWeight: FontWeight.w800, letterSpacing: -0.4);
    return Semantics(
      label: 'SurePesa',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SurePesaMark(size: size * 1.35),
          SizedBox(width: size * 0.3),
          Text.rich(TextSpan(children: [
            TextSpan(text: 'Sure', style: style.copyWith(color: onDark ? const Color(0xFFFF4B58) : surecomRed)),
            TextSpan(text: 'Pesa', style: style.copyWith(color: surecomOrange)),
          ])),
        ],
      ),
    );
  }
}

/// White rounded card on the grey ground.
class SpCard extends StatelessWidget {
  const SpCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Frosted glass over the page backdrop.
    return GlassPanel(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

/// A heading above a group: either a bold title with an optional action, or (with [caps]) the
/// small uppercase label used for grouped lists ("TODAY", "SECURITY").
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action, this.onAction, this.caps = false});

  final String title;
  final String? action;
  final VoidCallback? onAction;
  final bool caps;

  @override
  Widget build(BuildContext context) {
    final style = caps
        ? const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 0.7, color: SpColors.inkMuted)
        : const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: SpColors.ink);
    return Row(
      children: [
        Expanded(child: Text(caps ? title.toUpperCase() : title, style: style)),
        if (action != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(minimumSize: const Size(44, 36), padding: const EdgeInsets.symmetric(horizontal: 6)),
            child: Text(action!),
          ),
      ],
    );
  }
}

/// Rounded-square icon button (back, notifications, close). 44 px touch target.
class CircleIconButton extends StatelessWidget {
  const CircleIconButton({super.key, required this.icon, this.onPressed, this.badge = false, this.tooltip, this.onDark = false});

  final IconData icon;
  final VoidCallback? onPressed;
  final bool badge;
  final String? tooltip;

  /// Frosted-glass variant for dark hero surfaces.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Material(
          color: onDark ? const Color(0x14FFFFFF) : SpColors.surface,
          borderRadius: BorderRadius.circular(SpRadii.control),
          child: IconButton(
            icon: Icon(icon, size: 22),
            color: onDark ? Colors.white : SpColors.ink,
            tooltip: tooltip,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            onPressed: onPressed,
          ),
        ),
        if (badge)
          Positioned(
            right: 11,
            top: 10,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: SpColors.negative,
                shape: BoxShape.circle,
                border: Border.all(color: SpColors.surface, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

/// Initials in a rounded square ("NS"), for people and merchants.
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({super.key, required this.name, this.size = 40, this.onDark = false});

  final String? name;
  final double size;
  final bool onDark;

  static String initialsOf(String? name) {
    final words = (name ?? '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2);
    final s = words.map((w) => w[0].toUpperCase()).join();
    return s.isEmpty ? '·' : s;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onDark ? SpColors.ink : SpColors.line,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Text(
        initialsOf(name),
        style: TextStyle(
          fontSize: size * 0.32,
          fontWeight: FontWeight.w800,
          color: onDark ? SpColors.tealLight : SpColors.ink2,
        ),
      ),
    );
  }
}

/// Soft-coloured icon chip used at the start of list rows.
class IconChip extends StatelessWidget {
  const IconChip({super.key, required this.icon, this.color = SpColors.teal, this.background = SpColors.mint, this.size = 38});

  final IconData icon;
  final Color color;
  final Color background;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(size * 0.32)),
        child: Icon(icon, color: color, size: size * 0.5),
      );
}

enum PillTone { positive, warning, negative, neutral, info }

/// Status in words, on a soft background ("Completed", "In progress").
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.tone, this.icon});

  final String label;
  final PillTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      PillTone.positive => (SpColors.positive, SpColors.positiveSoft),
      PillTone.warning => (SpColors.warning, SpColors.warningSoft),
      PillTone.negative => (SpColors.negative, SpColors.negativeSoft),
      PillTone.info => (SpColors.info, SpColors.infoSoft),
      PillTone.neutral => (SpColors.ink2, SpColors.line),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
        Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}

/// An informative box that says what to do, never alarming: info, warning or security.
class InfoNotice extends StatelessWidget {
  const InfoNotice({super.key, required this.text, this.icon = Icons.info_outline_rounded, this.tone = PillTone.info});

  final String text;
  final IconData icon;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      PillTone.warning => (SpColors.warning, SpColors.warningSoft),
      PillTone.negative => (SpColors.negative, SpColors.negativeSoft),
      PillTone.positive => (SpColors.positive, SpColors.positiveSoft),
      PillTone.neutral => (SpColors.ink2, SpColors.surface),
      PillTone.info => (SpColors.info, SpColors.infoSoft),
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(SpRadii.control)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: tone == PillTone.neutral ? SpColors.teal : fg),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 13, height: 1.45))),
      ]),
    );
  }
}

/// The fixed reassurance line on sign-in and security screens.
class SecurityNote extends StatelessWidget {
  const SecurityNote({super.key});

  @override
  Widget build(BuildContext context) => const InfoNotice(
        icon: Icons.shield_outlined,
        tone: PillTone.neutral,
        text: 'SurePesa will never ask for your password or PIN by phone, SMS or email.',
      );
}

void showComingSoon(BuildContext context, String feature) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('$feature is coming in the next release.')));
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(error.toString()), backgroundColor: SpColors.negative));
}
