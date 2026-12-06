import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/models.dart';
import '../core/theme.dart';
import 'cards/cards_screen.dart';
import 'history_screen.dart';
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

  static void go(BuildContext context, ShellTab tab) =>
      context.getInheritedWidgetOfExactType<ShellNav>()?.goTo(tab);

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

  static NavigationDestination _destination(ShellTab tab) {
    const muted = Color(0xB3FFE6D6);
    final (IconData icon, IconData selected, String label) = switch (tab) {
      ShellTab.home => (Icons.home_outlined, Icons.home_rounded, 'Home'),
      ShellTab.services => (Icons.grid_view_rounded, Icons.grid_view_rounded, 'Services'),
      ShellTab.activity => (Icons.show_chart_rounded, Icons.show_chart_rounded, 'Activity'),
      ShellTab.cards => (Icons.credit_card_outlined, Icons.credit_card_rounded, 'Cards'),
      ShellTab.profile => (Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
    };
    return NavigationDestination(
      icon: Icon(icon, color: muted),
      selectedIcon: Icon(selected, color: SpColors.tealLight),
      label: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabsFor(AppScope.of(context).features);
    final tab = tabs.contains(_tab) ? _tab : ShellTab.home;
    return ShellNav(
      goTo: (t) {
        if (_tabsFor(AppScope.read(context).features).contains(t)) setState(() => _tab = t);
      },
      child: Scaffold(
        body: IndexedStack(index: tabs.indexOf(tab), children: [for (final t in tabs) _page(t)]),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            color: SpColors.night,
            border: Border(top: BorderSide(color: SpColors.glassBorder)),
          ),
          child: NavigationBar(
            selectedIndex: tabs.indexOf(tab),
            onDestinationSelected: (i) => setState(() => _tab = tabs[i]),
            backgroundColor: SpColors.night,
            surfaceTintColor: Colors.transparent,
            indicatorColor: const Color(0x33F57C12),
            height: 80,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xB3FFE6D6))),
            destinations: [for (final t in tabs) _destination(t)],
          ),
        ),
      ),
    );
  }
}
