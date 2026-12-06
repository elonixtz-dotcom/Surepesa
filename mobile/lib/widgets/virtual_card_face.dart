import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../state/card_models.dart';
import 'card_palette.dart';

/// The card as it looks in the app. With [details] it shows the full number and CVV
/// (only ever passed in right after a PIN check). Live cards carry a slow Solara aurora;
/// closed/failed cards mute to a flat grey.
class VirtualCardFace extends StatefulWidget {
  const VirtualCardFace({super.key, required this.card, this.details, this.compact = false});

  final VirtualCard card;
  final RevealedNumbers? details;
  final bool compact;

  @override
  State<VirtualCardFace> createState() => _VirtualCardFaceState();
}

class _VirtualCardFaceState extends State<VirtualCardFace> with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(vsync: this, duration: const Duration(seconds: 14))..repeat();

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final details = widget.details;
    final compact = widget.compact;
    final muted = card.isClosed || card.status == 'FAILED';
    final palette = CardPalette.of(card.colour);
    final number = details?.grouped ?? '••••  ••••  ••••  ${card.last4 ?? '----'}';
    return AspectRatio(
      aspectRatio: 1.586, // ISO/IEC 7810 ID-1, the shape of a bank card
      child: ClipRRect(
        borderRadius: BorderRadius.circular(compact ? 16 : 20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                  gradient: muted ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: palette.base),
                  color: muted ? SpColors.inkMuted : null),
            ),
            // The aurora: two slow-drifting brand lights — the card feels alive.
            if (!muted)
              AnimatedBuilder(
                animation: _drift,
                builder: (context, _) {
                  final t = _drift.value * 2 * math.pi;
                  return Stack(
                    children: [
                      _blob(Alignment(-0.8 + 0.35 * math.sin(t), -0.9 + 0.25 * math.cos(t * 0.8)), palette.lights[0], 240, 0.55),
                      _blob(Alignment(0.9 + 0.28 * math.cos(t * 0.7), 0.6 + 0.3 * math.sin(t)), palette.lights[1], 220, 0.45),
                      _blob(Alignment(0.1 + 0.3 * math.sin(t * 0.6 + 2), -0.2 + 0.2 * math.cos(t * 0.5)), palette.lights[2], 170, 0.25),
                    ],
                  );
                },
              ),
            // Top-light edge, so the face reads as glass.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(compact ? 16 : 20),
                  border: Border.all(color: Colors.white.withValues(alpha: muted ? 0.08 : 0.14)),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white.withValues(alpha: muted ? 0.04 : 0.09), Colors.transparent],
                    stops: const [0.0, 0.4],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(compact ? 16 : 20),
              child: DefaultTextStyle(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(card.nickname,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: compact ? 14 : 16)),
                        ),
                        Text('SurePesa',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                letterSpacing: 0.2,
                                color: muted ? SpColors.tealLight : palette.accent)),
                      ],
                    ),
                    const Spacer(),
                    // The chip and the contactless mark, where they sit on a real card.
                    Row(children: [
                      Opacity(opacity: muted ? 0.55 : 1, child: CardChip(width: compact ? 32 : 42)),
                      const SizedBox(width: 10),
                      Transform.rotate(
                        angle: math.pi / 2,
                        child: Icon(Icons.wifi_rounded, size: compact ? 18 : 22, color: Colors.white.withValues(alpha: 0.8)),
                      ),
                    ]),
                    SizedBox(height: compact ? 8 : 12),
                    // One line, always: it scales down on narrow cards rather than wrapping.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        number,
                        style: TextStyle(
                          fontSize: compact ? 16 : 20,
                          fontFamily: referenceStyle().fontFamily,
                          fontWeight: FontWeight.w500,
                          letterSpacing: details != null ? 1.6 : 1.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          shadows: muted ? null : [Shadow(color: palette.lights[0].withValues(alpha: 0.35), blurRadius: 14)],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 10 : 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        _Field(label: 'Expires', value: details?.expiry ?? card.expiry ?? '--/--'),
                        if (details != null) ...[
                          const SizedBox(width: 22),
                          _Field(label: 'CVV', value: details.cvv),
                        ],
                        const Spacer(),
                        Text(card.brand == 'MASTERCARD' ? 'mastercard' : 'VISA',
                            style: const TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, letterSpacing: 0.5)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (card.isFrozen) const _Frosted(),
          ],
        ),
      ),
    );
  }

  Widget _blob(Alignment alignment, Color color, double radius, double opacity) {
    return Align(
      alignment: alignment,
      child: Container(
        width: radius,
        height: radius,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)]),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: TextStyle(fontSize: 9, letterSpacing: 0.8, color: Colors.white.withValues(alpha: 0.7))),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
        ],
      );
}

class _Frosted extends StatelessWidget {
  const _Frosted();

  @override
  Widget build(BuildContext context) => Container(
        color: SpColors.infoSoft.withValues(alpha: 0.6),
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.ac_unit_rounded, size: 16, color: SpColors.info),
            SizedBox(width: 6),
            Text('Frozen', style: TextStyle(fontWeight: FontWeight.w700, color: SpColors.ink)),
          ]),
        ),
      );
}
