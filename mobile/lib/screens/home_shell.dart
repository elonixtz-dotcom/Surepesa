import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import '../state/models.dart';
import '../core/theme.dart';
import 'cards/cards_screen.dart';
import 'history_screen.dart';
import 'pay/scan_qr_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'services_screen.dart';

/// Main tabs: Home · Services · Activity · (Cards, when enabled) · Profile.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

enum ShellTab { home, services, activity, cards, profile }

/// Lets a screen inside the shell switch tabs ("See all" on Home opens Activity).
class ShellNav extends InheritedWidget {
  const ShellNav({super.key, required this.goTo, required super.child});

  final void Function(ShellTab tab) goTo;

  static void go(BuildContext context, ShellTab tab) => context.getInheritedWidgetOfExactType<ShellNav>()?.goTo(tab);

  @override
  bool updateShouldNotify(ShellNav oldWidget) => false;
}

class _HomeShellState extends State<HomeShell> {
  ShellTab _tab = ShellTab.home;

  /// The tabs to show; Cards only when the API serves the cards module.
  static List<ShellTab> _tabsFor(AppFeatures features) => [
        for (final t in ShellTab.values)
          if (t != ShellTab.cards || features.cards) t,
      ];

  static Widget _page(ShellTab tab) => switch (tab) {
        ShellTab.home => const HomeScreen(),
        ShellTab.services => const ServicesScreen(),
        ShellTab.activity => const HistoryScreen(),
        ShellTab.cards => const CardsScreen(asTab: true),
        ShellTab.profile => const ProfileScreen(),
      };

  /// Four tabs around the Scan button. With Cards on, Profile moves behind the avatar on Home.
  static List<ShellTab> _barTabs(List<ShellTab> tabs) => tabs.length > 4
      ? [
          for (final t in tabs)
            if (t != ShellTab.profile) t
        ]
      : tabs;

  static (IconData, IconData, String) _look(ShellTab tab) => switch (tab) {
        ShellTab.home => (Icons.home_outlined, Icons.home_rounded, 'Home'),
        ShellTab.services => (Icons.grid_view_outlined, Icons.grid_view_rounded, 'Services'),
        ShellTab.activity => (Icons.show_chart_rounded, Icons.show_chart_rounded, 'Activity'),
        ShellTab.cards => (Icons.credit_card_outlined, Icons.credit_card_rounded, 'Cards'),
        ShellTab.profile => (Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
      };

  @override
  Widget build(BuildContext context) {
    final tabs = _tabsFor(AppScope.of(context).features);
    final tab = tabs.contains(_tab) ? _tab : ShellTab.home;
    return ShellNav(
      goTo: (t) {
        if (_tabsFor(AppScope.read(context).features).contains(t)) setState(() => _tab = t);
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(index: tabs.indexOf(tab), children: [for (final t in tabs) _page(t)]),
        bottomNavigationBar: _ShellBar(
          tabs: _barTabs(tabs),
          current: tab,
          onTab: (t) => setState(() => _tab = t),
          onScan: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanQrScreen())),
        ),
      ),
    );
  }
}

/// The tab bar: the tabs split either side of a raised round Scan button that sits in a notch
/// cut into the bar. Scanning is the quickest way to pay, so it is always one tap away. The
/// button's ring breathes slowly to draw the eye, and stops under reduced motion.
class _ShellBar extends StatelessWidget {
  const _ShellBar({required this.tabs, required this.current, required this.onTab, required this.onScan});

  final List<ShellTab> tabs;
  final ShellTab current;
  final ValueChanged<ShellTab> onTab;
  final VoidCallback onScan;

  static const _rise = 26.0; // how far the button rises above the bar
  static const _barHeight = 68.0;
  static const _button = 64.0;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final half = (tabs.length / 2).ceil();
    final left = tabs.sublist(0, half);
    final right = tabs.sublist(half);
    Widget item(ShellTab t) {
      final (icon, selected, label) = _HomeShellState._look(t);
      return Expanded(child: _BarItem(icon: icon, selectedIcon: selected, label: label, selected: t == current, onTap: () => onTab(t)));
    }

    return SizedBox(
      height: _rise + _barHeight + bottom,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: _rise,
            // Smoked glass: the page scrolls on behind the bar, blurred.
            child: ClipPath(
              clipper: const _NotchClip(_button / 2 + 7),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: CustomPaint(painter: _NotchedBar(notchRadius: _button / 2 + 7)),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: _rise,
            height: _barHeight,
            child: Row(
              children: [
                // Equal halves keep the notch centred even with an odd number of tabs.
                Expanded(child: Row(children: [...left.map(item)])),
                const SizedBox(width: _button + 20),
                Expanded(child: Row(children: [...right.map(item)])),
              ],
            ),
          ),
          Positioned(
            top: _rise - _button / 2 + 2,
            left: 0,
            right: 0,
            child: Center(child: _ScanButton(size: _button, onTap: onScan)),
          ),
        ],
      ),
    );
  }
}

Path _barShape(Size size, double notchRadius) {
  final bar = Path()
    ..addRRect(RRect.fromRectAndCorners(Offset.zero & size, topLeft: const Radius.circular(22), topRight: const Radius.circular(22)));
  final notch = Path()..addOval(Rect.fromCircle(center: Offset(size.width / 2, 2), radius: notchRadius));
  return Path.combine(PathOperation.difference, bar, notch);
}

class _NotchClip extends CustomClipper<Path> {
  const _NotchClip(this.notchRadius);

  final double notchRadius;

  @override
  Path getClip(Size size) => _barShape(size, notchRadius);

  @override
  bool shouldReclip(_NotchClip old) => old.notchRadius != notchRadius;
}

class _NotchedBar extends CustomPainter {
  _NotchedBar({required this.notchRadius});

  final double notchRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _barShape(size, notchRadius);
    canvas.drawPath(
      shape,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [SpColors.nightRaised.withValues(alpha: 0.72), SpColors.night.withValues(alpha: 0.86)],
        ).createShader(Offset.zero & size),
    );
    // A thin warm rim along the top edge.
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(colors: [
          SpColors.glassBorder,
          SpColors.teal.withValues(alpha: 0.55),
          SpColors.glassBorder,
        ]).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_NotchedBar old) => old.notchRadius != notchRadius;
}

class _BarItem extends StatelessWidget {
  const _BarItem({required this.icon, required this.selectedIcon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? SpColors.tealLight : const Color(0xB3FFE6D6);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        radius: 32,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: selected ? 1.12 : 1,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutBack,
              child: Icon(selected ? selectedIcon : icon, color: color, size: 23),
            ),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: color)),
            const SizedBox(height: 4),
            // A short glowing bar under the current tab.
            AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              width: selected ? 18 : 0,
              height: 3,
              decoration: BoxDecoration(
                color: SpColors.tealLight,
                borderRadius: BorderRadius.circular(2),
                boxShadow: [if (selected) BoxShadow(color: SpColors.teal.withValues(alpha: 0.8), blurRadius: 8)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanButton extends StatefulWidget {
  const _ScanButton({required this.size, required this.onTap});

  final double size;
  final VoidCallback onTap;

  @override
  State<_ScanButton> createState() => _ScanButtonState();
}

class _ScanButtonState extends State<_ScanButton> with TickerProviderStateMixin {
  late final AnimationController _breathe = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 120));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _breathe.stop();
    } else if (!_breathe.isAnimating) {
      _breathe.repeat();
    }
  }

  @override
  void dispose() {
    _breathe.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Semantics(
      button: true,
      label: 'Scan to pay',
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: (_) => _press.forward(),
        onTapCancel: () => _press.reverse(),
        onTapUp: (_) => _press.animateBack(0, duration: const Duration(milliseconds: 420), curve: Curves.elasticOut),
        onTap: () {
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedBuilder(
          animation: Listenable.merge([_breathe, _press]),
          builder: (context, _) {
            final b = (math.sin(_breathe.value * 2 * math.pi) + 1) / 2; // 0..1..0
            final wave = _breathe.value; // a ring spreading out once per breath
            return Transform.scale(
              scale: 1 - 0.08 * _press.value,
              child: SizedBox(
                width: s + 24,
                height: s + 24,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (_breathe.isAnimating)
                      Container(
                        width: s + 20 * wave,
                        height: s + 20 * wave,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: SpColors.tealLight.withValues(alpha: 0.45 * (1 - wave)), width: 1.5),
                        ),
                      ),
                    Container(
                      width: s,
                      height: s,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const RadialGradient(colors: [SpColors.nightRaised, SpColors.nightDeep], radius: 0.9),
                        border: Border.all(color: Color.lerp(SpColors.teal, SpColors.tealLight, b)!, width: 2),
                        boxShadow: [
                          BoxShadow(color: SpColors.teal.withValues(alpha: 0.35 + 0.25 * b), blurRadius: 14 + 10 * b),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.qr_code_scanner_rounded, color: SpColors.tealLight, size: 24),
                          const SizedBox(height: 1),
                          Text('Scan',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 10.5, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
