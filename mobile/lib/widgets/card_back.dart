import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../state/card_models.dart';
import 'card_palette.dart';
import 'code128.dart';

/// The back of a virtual card, laid out like a bank card's: magnetic stripe, signature panel
/// with the CVV, and a barcode of the SurePesa number the card is registered to. Another
/// SurePesa user can scan that barcode to send money to the card holder.
class CardBack extends StatelessWidget {
  const CardBack({super.key, required this.card, required this.holderName, required this.phone, this.details});

  final VirtualCard card;
  final String holderName;

  /// The registered SurePesa number, +2557XXXXXXXX.
  final String? phone;

  /// The CVV appears only while the details are revealed (after a PIN check).
  final RevealedNumbers? details;

  @override
  Widget build(BuildContext context) {
    final muted = card.isClosed || card.status == 'FAILED';
    final digits = phone?.replaceAll(RegExp(r'\D'), '');
    return AspectRatio(
      aspectRatio: 1.586,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: muted
                ? null
                : LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: CardPalette.of(card.colour).base,
                  ),
            color: muted ? SpColors.inkMuted : null,
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            borderRadius: BorderRadius.circular(20),
          ),
          child: LayoutBuilder(builder: (context, box) {
            final h = box.maxHeight;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: h * 0.07),
                // Magnetic stripe.
                Container(height: h * 0.16, color: const Color(0xFF0B0705)),
                SizedBox(height: h * 0.05),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: h * 0.08),
                  child: Row(
                    children: [
                      Expanded(child: _SignaturePanel(name: holderName, height: h * 0.13)),
                      const SizedBox(width: 8),
                      Container(
                        height: h * 0.13,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                        child: Text(
                          details?.cvv ?? '•••',
                          semanticsLabel: details == null ? 'CVV hidden' : 'CVV ${details!.cvv}',
                          style: const TextStyle(
                            color: SpColors.ink,
                            fontWeight: FontWeight.w700,
                            fontStyle: FontStyle.italic,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (digits != null && digits.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: h * 0.08),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            label: 'Barcode of the registered number',
                            child: Code128Barcode(data: digits, color: SpColors.ink, height: h * 0.17),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            formatPhone(phone!),
                            style: referenceStyle(size: 11, color: SpColors.ink).copyWith(letterSpacing: 1.2),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(h * 0.08, 6, h * 0.08, h * 0.06),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Registered SurePesa number · ${card.nickname}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 9.5, color: Colors.white.withValues(alpha: 0.62)),
                        ),
                      ),
                      Text('SurePesa',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11, color: CardPalette.of(card.colour).accent)),
                    ],
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

/// "+255 712 000 001"
String formatPhone(String e164) {
  final d = e164.replaceAll(RegExp(r'\D'), '');
  if (d.length != 12) return e164;
  return '+${d.substring(0, 3)} ${d.substring(3, 6)} ${d.substring(6, 9)} ${d.substring(9)}';
}

class _SignaturePanel extends StatelessWidget {
  const _SignaturePanel({required this.name, required this.height});

  final String name;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        // The faint diagonal print of a signature strip.
        gradient: const LinearGradient(
          colors: [Color(0xFFF7EFE8), Color(0xFFEFE2D6), Color(0xFFF7EFE8), Color(0xFFEFE2D6)],
          stops: [0, 0.25, 0.5, 0.75],
          tileMode: TileMode.repeated,
          begin: Alignment(-1, -1),
          end: Alignment(-0.9, -0.6),
        ),
      ),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: SpColors.ink2, fontStyle: FontStyle.italic, fontWeight: FontWeight.w600, fontSize: 12.5),
      ),
    );
  }
}

/// Turns a card over around its vertical axis. Several [FlipCard]s that share one [flipped]
/// notifier turn together (the card and its reflection on the stage).
class FlipCard extends StatefulWidget {
  const FlipCard({super.key, required this.flipped, required this.front, required this.back});

  final ValueNotifier<bool> flipped;
  final Widget front;
  final Widget back;

  @override
  State<FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends State<FlipCard> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
    value: widget.flipped.value ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    widget.flipped.addListener(_follow);
  }

  @override
  void didUpdateWidget(FlipCard old) {
    super.didUpdateWidget(old);
    if (old.flipped != widget.flipped) {
      old.flipped.removeListener(_follow);
      widget.flipped.addListener(_follow);
    }
  }

  void _follow() {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final target = widget.flipped.value ? 1.0 : 0.0;
    if (still) {
      _turn.value = target;
    } else {
      _turn.animateTo(target, curve: Curves.easeInOutCubic);
    }
  }

  @override
  void dispose() {
    widget.flipped.removeListener(_follow);
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, _) {
        final angle = _turn.value * math.pi;
        final showBack = angle > math.pi / 2;
        // A slight lift at the halfway point, so the turn has weight.
        final lift = 1 + 0.04 * math.sin(angle);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateY(angle)
            ..scaleByDouble(lift, lift, 1, 1),
          child: showBack
              ? Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.rotationY(math.pi),
                  child: widget.back,
                )
              : widget.front,
        );
      },
    );
  }
}
