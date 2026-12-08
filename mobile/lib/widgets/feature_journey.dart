import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

// PushBill and Circles once had their own colours. They now share the app's accent so every
// screen looks like one app; the names stay so callers need no change.
const pushBillBlue = SpColors.teal;
const circleEmerald = SpColors.teal;

/// Feature screens use the app's own theme. [accent] and [dark] are kept for callers.
ThemeData journeyTheme(BuildContext context, Color accent, Color dark) => Theme.of(context);

/// A feature screen's opening heading, in the same style as Send money and PushBill: a large
/// title, a short line under it, and optionally something below. [icon], [accent], [dark] and
/// [eyebrow] are kept for callers and no longer drawn.
class JourneyHero extends StatelessWidget {
  const JourneyHero(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.icon,
      required this.accent,
      required this.dark,
      this.eyebrow = 'SUREPESA',
      this.child});
  final String title, subtitle, eyebrow;
  final IconData icon;
  final Color accent, dark;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.4)),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(color: SpColors.inkMuted, fontSize: 13, height: 1.4)),
          if (child != null) ...[const SizedBox(height: 14), child!],
        ]),
      );
}

class JourneyProgress extends StatelessWidget {
  const JourneyProgress({super.key, required this.label, required this.accent, this.icon = Icons.sync_rounded});
  final String label;
  final Color accent;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Semantics(
      liveRegion: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: accent.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: .16))),
        child: Row(children: [
          SizedBox(
              width: 36,
              height: 36,
              child: Stack(alignment: Alignment.center, children: [
                if (!MediaQuery.disableAnimationsOf(context))
                  CircularProgressIndicator(strokeWidth: 2.5, color: accent, backgroundColor: accent.withValues(alpha: .15)),
                Icon(icon, size: 17, color: accent),
              ])),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w700))),
        ]),
      ));
}

class JourneySteps extends StatelessWidget {
  const JourneySteps({super.key, required this.step, required this.labels, required this.accent});
  final int step;
  final List<String> labels;
  final Color accent;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('STEP ${step + 1} OF ${labels.length}  /  ${labels[step].toUpperCase()}',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: accent)),
        const SizedBox(height: 9),
        Row(
            children: List.generate(
                labels.length,
                (i) => Expanded(
                    child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
                        height: 4,
                        margin: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 5),
                        decoration: BoxDecoration(
                            color: i <= step ? accent : accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(5)))))),
      ]);
}

void journeyFeedback() {
  HapticFeedback.selectionClick();
}
