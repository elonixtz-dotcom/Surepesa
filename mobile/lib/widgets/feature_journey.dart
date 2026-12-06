import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const pushBillBlue = Color(0xFF3456BB);
const circleEmerald = Color(0xFF13765D);

/// Scope feature accents without changing the main SurePesa theme.
ThemeData journeyTheme(BuildContext context, Color accent, Color dark) {
  final base = Theme.of(context);
  final scheme = ColorScheme.fromSeed(seedColor: accent, primary: accent, onPrimary: Colors.white);
  final border = OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: accent, width: 2));
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF5F8FA),
    appBarTheme: base.appBarTheme.copyWith(backgroundColor: dark),
    filledButtonTheme: FilledButtonThemeData(style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
      backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.disabled) ? accent.withValues(alpha: .35) : accent),
      foregroundColor: const WidgetStatePropertyAll(Colors.white),
    )),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(focusedBorder: border, floatingLabelStyle: TextStyle(color: accent, fontWeight: FontWeight.w600)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(backgroundColor: accent, foregroundColor: Colors.white),
  );
}

/// Glass is limited to the feature hero so text and form controls stay readable.
class JourneyHero extends StatelessWidget {
  const JourneyHero({super.key, required this.title, required this.subtitle, required this.icon, required this.accent, required this.dark, this.eyebrow = 'SUREPESA', this.child});
  final String title, subtitle, eyebrow;
  final IconData icon;
  final Color accent, dark;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [dark, accent])),
    child: Stack(children: [
      Positioned(right: -24, top: -38, child: Container(width: 155, height: 155, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white24, width: 22)))),
      Positioned(right: 48, bottom: -72, child: Container(width: 150, height: 150, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white12))),
      Padding(padding: const EdgeInsets.all(10), child: ClipRRect(borderRadius: BorderRadius.circular(17), child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .08), borderRadius: BorderRadius.circular(17), border: Border.all(color: Colors.white24)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, color: Colors.white, size: 20), const SizedBox(width: 9), Expanded(child: Text(eyebrow, style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.5)))]),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 24, height: 1.15)),
            const SizedBox(height: 6),
            Text(subtitle, style: const TextStyle(color: Colors.white, height: 1.4, fontSize: 13)),
            if (child != null) ...[const SizedBox(height: 14), child!],
          ]),
        ),
      ))),
    ]),
  );
}

class JourneyProgress extends StatelessWidget {
  const JourneyProgress({super.key, required this.label, required this.accent, this.icon = Icons.sync_rounded});
  final String label;
  final Color accent;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Semantics(liveRegion: true, label: label, child: Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: accent.withValues(alpha: .06), borderRadius: BorderRadius.circular(16), border: Border.all(color: accent.withValues(alpha: .16))),
    child: Row(children: [
      SizedBox(width: 36, height: 36, child: Stack(alignment: Alignment.center, children: [
        if (!MediaQuery.disableAnimationsOf(context)) CircularProgressIndicator(strokeWidth: 2.5, color: accent, backgroundColor: accent.withValues(alpha: .15)),
        Icon(icon, size: 17, color: accent),
      ])),
      const SizedBox(width: 12), Expanded(child: Text(label, style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w700))),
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
    Text('STEP ${step + 1} OF ${labels.length}  /  ${labels[step].toUpperCase()}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: accent)),
    const SizedBox(height: 9),
    Row(children: List.generate(labels.length, (i) => Expanded(child: AnimatedContainer(duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200), height: 4, margin: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 5), decoration: BoxDecoration(color: i <= step ? accent : accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(5)))))),
  ]);
}

void journeyFeedback() {
  HapticFeedback.selectionClick();
}
