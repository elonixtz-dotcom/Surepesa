import 'dart:async';
import 'dart:ui' show ImageFilter, FontFeature;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'pos_engine.dart';
import 'pos_api.dart';
import 'pos_design.dart';

// The SurePesa family palette: warm ground, SurePesa orange, night surfaces.
const ink = Color(0xFF1D140E);
const deep = nightRaised;
const mint = Color(0xFFFFE6D6); // accent tint, and soft text on night
const green = Color(0xFFD9480F); // the primary accent (SurePesa orange)
const success = Color(0xFF127A4B); // paid, connected, verified
const paper = Color(0xFFFBF7F3);
const muted = Color(0xFF6B5A4E);
const amber = Color(0xFF9A5B00);
const champagne = duskHot;
const lilac = duskPale;
const hairline = Color(0xFFEADBCF);

/// --dart-define=POS_DEMO=true runs the offline preview terminal with no API, for local design work.
void main() => runApp(
      SurePesaPos(
        engine: const bool.fromEnvironment('POS_DEMO') ? PosEngine() : null,
      ),
    );

class SurePesaPos extends StatefulWidget {
  const SurePesaPos({super.key, this.engine});
  final PosEngine? engine;
  @override
  State<SurePesaPos> createState() => _SurePesaPosState();
}

class _SurePesaPosState extends State<SurePesaPos> {
  late final PosEngine engine;
  @override
  void initState() {
    super.initState();
    engine = widget.engine ??
        PosEngine(api: PosApi(), store: BrowserEnrollmentStore());
    if (!engine.initialized) unawaited(engine.initialize());
  }

  @override
  void dispose() {
    engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SurePesa POS',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: green, surface: paper),
          scaffoldBackgroundColor: paper,
          textTheme: const TextTheme(
            headlineLarge: TextStyle(
              fontWeight: FontWeight.w700,
              letterSpacing: -1.4,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            headlineSmall: TextStyle(
              fontWeight: FontWeight.w800,
              letterSpacing: -.6,
            ),
            titleLarge:
                TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.3),
            titleMedium: TextStyle(fontWeight: FontWeight.w700),
          ).apply(bodyColor: ink, displayColor: ink),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: green,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: green,
              side: const BorderSide(color: green),
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
          navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: Color(0xFFFFFCF9),
            indicatorColor: Color(0xFFFDE3D3),
            height: 66,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          ),
        ),
        home: PosHome(engine: engine),
      );
}

class Brand extends StatelessWidget {
  const Brand({super.key, this.light = false});
  final bool light;
  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Semantics(
          label: 'SurePesa POS',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SurePesaMark(size: 34),
              const SizedBox(width: 7),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Sure',
                      style: TextStyle(
                        color: light ? const Color(0xFFFF4B58) : surecomRed,
                      ),
                    ),
                    const TextSpan(
                      text: 'Pesa',
                      style: TextStyle(color: surecomOrange),
                    ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.8,
                ),
              ),
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: light ? Colors.white.withValues(alpha: .12) : ink,
                ),
                child: const Text(
                  'POS',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.6,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

class PearlCanvas extends StatelessWidget {
  const PearlCanvas({super.key, required this.child, this.dark = false});
  final Widget child;
  final bool dark;
  @override
  Widget build(BuildContext context) => AuroraCanvas(dark: dark, child: child);
}

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.dark = false,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final bool dark;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
          child: Container(
            width: double.infinity,
            padding: padding,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [
                        Colors.white.withValues(alpha: .13),
                        Colors.white.withValues(alpha: .055),
                      ]
                    : [
                        Colors.white.withValues(alpha: .98),
                        Colors.white.withValues(alpha: .86),
                      ],
              ),
              borderRadius: BorderRadius.circular(23),
              border: Border.all(
                color: dark ? Colors.white.withValues(alpha: .16) : hairline,
              ),
              boxShadow: dark
                  ? null
                  : [
                      BoxShadow(
                        color: const Color(0xFFB8460A).withValues(alpha: .06),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
            ),
            child: child,
          ),
        ),
      );
}

class SandboxTag extends StatelessWidget {
  const SandboxTag({super.key, this.light = false});
  final bool light;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Test mode. No real payments.',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: light
                ? Colors.white.withValues(alpha: .13)
                : const Color(0xFFFDF1DC),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            'TEST MODE',
            style: TextStyle(
              color: light ? mint : amber,
              fontSize: 9,
              letterSpacing: .6,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      );
}

class PosHome extends StatefulWidget {
  const PosHome({super.key, required this.engine});
  final PosEngine engine;
  @override
  State<PosHome> createState() => _PosHomeState();
}

class _PosHomeState extends State<PosHome> {
  int tab = 0;
  String digits = '';
  bool opening = false;
  String terminalPin = '';
  String? pinError;
  bool pinBusy = false;
  PosEngine get engine => widget.engine;
  int get amount => int.tryParse(digits) ?? 0;

  void tactile() {
    if (engine.haptics) HapticFeedback.selectionClick();
  }

  void keyTap(String key) {
    tactile();
    setState(() {
      if (key == 'clear') {
        digits = '';
      } else if (key == 'back') {
        if (digits.isNotEmpty) digits = digits.substring(0, digits.length - 1);
      } else if (digits.length < 8) {
        final value = int.tryParse(digits + key) ?? 0;
        digits = value == 0 ? '' : value.toString();
      }
    });
  }

  void pinTap(String key) {
    tactile();
    setState(() {
      pinError = null;
      if (key == 'back') {
        if (terminalPin.isNotEmpty) {
          terminalPin = terminalPin.substring(0, terminalPin.length - 1);
        }
      } else if (terminalPin.length < 6) {
        terminalPin += key;
      }
    });
  }

  Future<void> unlockTerminal() async {
    if (pinBusy) return;
    setState(() {
      pinBusy = true;
      pinError = null;
    });
    try {
      final unlocked = await engine.unlockTerminal(terminalPin);
      if (mounted) {
        setState(() {
          terminalPin = '';
          pinError = unlocked ? null : 'Incorrect PIN. Try again.';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          terminalPin = '';
          pinError = error.toString();
        });
      }
    } finally {
      if (mounted) setState(() => pinBusy = false);
    }
  }

  Future<void> connectMerchant({bool recovering = false}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // Swipe dismissal bypasses PopScope; a saved terminal stays protected.
      enableDrag: !engine.paired,
      backgroundColor: paper,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => ConnectTerminalSheet(
        engine: engine,
        recovering: recovering,
        replacing: engine.paired && !recovering,
      ),
    );
    if (mounted) {
      setState(() {
        digits = '';
        terminalPin = '';
        pinError = null;
        tab = 0;
      });
    }
  }

  Future<void> openCheckout({BillSelection? bill}) async {
    if (opening || !engine.active || (bill == null && amount == 0)) return;
    opening = true;
    tactile();
    final saleAmount = bill?.amount ?? amount;
    final key = engine.newRequestKey();
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CheckoutWizard(
            engine: engine,
            amount: saleAmount,
            bill: bill,
            requestKey: key,
            onCreated: () {
              if (mounted) setState(() => digits = '');
            },
          ),
        ),
      );
    } finally {
      opening = false;
    }
  }

  Future<void> openBills() async {
    if (opening || !engine.active) return;
    opening = true;
    BillSelection? bill;
    try {
      bill = await showModalBottomSheet<BillSelection>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: paper,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => BillQuickSheet(engine: engine),
      );
    } finally {
      opening = false;
    }
    if (mounted && bill != null) await openCheckout(bill: bill);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: engine,
        builder: (context, _) {
          if (!engine.initialized) {
            return const Scaffold(
              backgroundColor: deep,
              body: Center(child: CircularProgressIndicator(color: mint)),
            );
          }
          if (!engine.active) return activation();
          return Scaffold(
            appBar: AppBar(
              backgroundColor: paper,
              surfaceTintColor: Colors.transparent,
              title: const Brand(),
              actions: [
                const SandboxTag(),
                const SizedBox(width: 10),
                IconButton(
                  tooltip: 'Lock terminal',
                  onPressed: () {
                    setState(() {
                      digits = '';
                      tab = 0;
                    });
                    engine.lock();
                  },
                  icon: const Icon(Icons.lock_outline_rounded),
                ),
              ],
            ),
            body: PearlCanvas(
              child: SafeArea(
                top: false,
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  child: tab == 0
                      ? collect()
                      : tab == 1
                          ? activity()
                          : tab == 2
                              ? shift()
                              : settings(),
                ),
              ),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: tab,
              onDestinationSelected: (i) {
                tactile();
                setState(() => tab = i);
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale),
                  label: 'Collect',
                ),
                NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Activity',
                ),
                NavigationDestination(
                  icon: Icon(Icons.bar_chart_rounded),
                  label: 'Shift',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            ),
          );
        },
      );

  Widget frame(String id, Widget child) => SingleChildScrollView(
        key: ValueKey(id),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: child,
          ),
        ),
      );

  Widget activation() => Scaffold(
        backgroundColor: deep,
        body: PearlCanvas(
          dark: true,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 350),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Row(
                        children: [
                          Expanded(child: Brand(light: true)),
                          SizedBox(width: 8),
                          SandboxTag(light: true),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Glass(
                        dark: true,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Center(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Color(0x66FF7A33),
                                      blurRadius: 36,
                                    ),
                                  ],
                                ),
                                child: SurePesaMark(size: 58),
                              ),
                            ),
                            const SizedBox(height: 9),
                            Text(
                              engine.hasDemoPin
                                  ? 'Welcome back'
                                  : 'Preview terminal',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 25,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -.7,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              engine.paired
                                  ? '${engine.businessName} · ${engine.outletName}'
                                  : 'Offline preview · Not connected',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: mint, fontSize: 12),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              engine.hasDemoPin
                                  ? 'Enter your six-digit PIN.'
                                  : 'Choose a six-digit test PIN.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xB3FFE6D6),
                                fontSize: 12,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Semantics(
                              label:
                                  '${terminalPin.length} of 6 digits entered',
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (var i = 0; i < 6; i++)
                                    AnimatedScale(
                                      scale: i < terminalPin.length ? 1.15 : 1,
                                      duration:
                                          const Duration(milliseconds: 260),
                                      curve: Curves.elasticOut,
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 160),
                                        width: 14,
                                        height: 14,
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i < terminalPin.length
                                              ? duskHot
                                              : Colors.transparent,
                                          border: Border.all(
                                            color: i < terminalPin.length
                                                ? duskHot
                                                : mint.withValues(alpha: .6),
                                          ),
                                          boxShadow: i < terminalPin.length
                                              ? const [
                                                  BoxShadow(
                                                    color: Color(0x88FF7A33),
                                                    blurRadius: 10,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (pinError != null)
                              Text(
                                pinError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFFFFC7A9),
                                  fontSize: 12,
                                ),
                              ),
                            const SizedBox(height: 8),
                            GridView.count(
                              crossAxisCount: 3,
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                              mainAxisExtent: 49,
                              children: [
                                for (final key in [
                                  '1',
                                  '2',
                                  '3',
                                  '4',
                                  '5',
                                  '6',
                                  '7',
                                  '8',
                                  '9',
                                  '',
                                  '0',
                                  'back',
                                ])
                                  if (key.isEmpty)
                                    const SizedBox.shrink()
                                  else
                                    PressKey(
                                      key: ValueKey('pin-$key'),
                                      color:
                                          Colors.white.withValues(alpha: .07),
                                      pressedColor: dusk.withValues(alpha: .35),
                                      radius: 14,
                                      semanticLabel:
                                          key == 'back' ? 'Delete digit' : key,
                                      onTap: pinBusy ? null : () => pinTap(key),
                                      child: key == 'back'
                                          ? const Icon(
                                              Icons.backspace_outlined,
                                              color: Colors.white,
                                              size: 21,
                                            )
                                          : Text(
                                              key,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 23,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                    ),
                              ],
                            ),
                            const SizedBox(height: 13),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: dusk,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor:
                                    Colors.white.withValues(
                                  alpha: .10,
                                ),
                                disabledForegroundColor:
                                    Colors.white.withValues(
                                  alpha: .45,
                                ),
                              ),
                              onPressed: terminalPin.length == 6 && !pinBusy
                                  ? unlockTerminal
                                  : null,
                              icon: const Icon(Icons.lock_open_rounded),
                              label: Text(
                                pinBusy
                                    ? 'Unlocking…'
                                    : engine.hasDemoPin
                                        ? 'Unlock terminal'
                                        : 'Activate terminal',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 13),
                      Text(
                        engine.paired
                            ? 'Test environment · No real funds.\nYour merchant enrollment is remembered on this browser.'
                            : 'Offline preview · No real funds.\nPreview payments do not appear in your merchant dashboard.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0x99FFE6D6),
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                      if (engine.connectionError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            engine.connectionError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Color(0xFFFFD4AF)),
                          ),
                        ),
                      if (engine.canConnect) ...[
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: mint,
                            side: const BorderSide(color: mint),
                          ),
                          onPressed: pinBusy ? null : connectMerchant,
                          icon: const Icon(Icons.link_rounded),
                          label: Text(
                            engine.paired
                                ? 'Connect another terminal'
                                : 'Connect merchant',
                          ),
                        ),
                        if (engine.paired)
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: mint),
                            onPressed: pinBusy
                                ? null
                                : () => connectMerchant(recovering: true),
                            child: const Text('Forgot PIN?'),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget collect() => frame(
        'collect',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        engine.terminalLabel.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          color: muted,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                        ),
                      ),
                      Text(
                        engine.paired ? engine.outletName : 'Mikocheni',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE3F4EA),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _LiveDot(),
                      const SizedBox(width: 5),
                      Text(
                        engine.paired
                            ? engine.connectionError == null
                                ? 'Connected'
                                : 'Sync paused'
                            : 'Preview',
                        style: const TextStyle(
                          color: success,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (!engine.paired && engine.canConnect)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Glass(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Connect to your merchant dashboard',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const Text(
                        'Preview payments stay on this screen. Pair a terminal to start shared testing.',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                      TextButton.icon(
                        onPressed: connectMerchant,
                        icon: const Icon(Icons.link),
                        label: const Text('Connect merchant'),
                      ),
                    ],
                  ),
                ),
              ),
            if (engine.connectionError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  engine.connectionError!,
                  style: const TextStyle(color: amber),
                ),
              ),
            if (engine.pending > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: OutlinedButton.icon(
                  onPressed: () => setState(() => tab = 1),
                  icon: const Icon(Icons.timelapse_rounded),
                  label: Text('${engine.pending} pending payments'),
                ),
              ),
            Reveal(index: 1, child: amountCard()),
            const SizedBox(height: 12),
            Reveal(
              index: 3,
              child: AnimatedScale(
                scale: amount > 0 ? 1 : .98,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                child: FilledButton.icon(
                  onPressed: amount > 0 ? () => openCheckout() : null,
                  icon: const Icon(Icons.arrow_forward_rounded),
                  label: const Text('Continue'),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Reveal(
              index: 4,
              child: OutlinedButton.icon(
                onPressed: openBills,
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Pay bills'),
              ),
            ),
          ],
        ),
      );

  Widget amountCard() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              color: night,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFD9480F)
                      .withValues(alpha: amount > 0 ? .30 : .16),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: AuroraCanvas(
              dark: true,
              fill: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 17, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Text(
                          'NEW PAYMENT',
                          style: TextStyle(
                            color: champagne,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            fontSize: 10,
                          ),
                        ),
                        Spacer(),
                        Icon(Icons.point_of_sale_rounded,
                            color: duskHot, size: 22),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Amount to collect',
                      style: TextStyle(color: Color(0xB3FFE6D6), fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: RollingText(
                        tzs(amount),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 43,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.2,
                          fontFeatures: [FontFeature.tabularFigures()],
                          shadows: [
                            Shadow(color: Color(0x66FF7A33), blurRadius: 22),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Glass(
            padding: const EdgeInsets.all(9),
            child: GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              mainAxisExtent: 48,
              children: [
                for (final key in [
                  '1',
                  '2',
                  '3',
                  '4',
                  '5',
                  '6',
                  '7',
                  '8',
                  '9',
                  'clear',
                  '0',
                  'back',
                ])
                  PressKey(
                    color: key == 'clear' || key == 'back'
                        ? const Color(0xFFF6ECE4)
                        : Colors.white,
                    pressedColor: const Color(0xFFFDDCC8),
                    radius: 14,
                    semanticLabel: key == 'back'
                        ? 'Delete digit'
                        : key == 'clear'
                            ? 'Clear amount'
                            : key,
                    onTap: () => keyTap(key),
                    child: key == 'back'
                        ? const Icon(Icons.backspace_outlined,
                            color: ink, size: 21)
                        : Text(
                            key == 'clear' ? 'AC' : key,
                            style: TextStyle(
                              color: key == 'clear' ? green : ink,
                              fontSize: key == 'clear' ? 13 : 24,
                              fontWeight: key == 'clear'
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                            ),
                          ),
                  ),
              ],
            ),
          ),
        ],
      );

  Widget activity() => frame(
        'activity',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Terminal activity',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              engine.paired
                  ? 'Shared with merchant · Latest 100 payments'
                  : 'Offline preview · Current session',
              style: const TextStyle(color: muted),
            ),
            if (engine.paired)
              TextButton.icon(
                onPressed: engine.syncing ? null : engine.refresh,
                icon: const Icon(Icons.sync),
                label:
                    Text(engine.syncing ? 'Refreshing…' : 'Refresh activity'),
              ),
            if (engine.connectionError != null)
              Text(engine.connectionError!,
                  style: const TextStyle(color: amber)),
            const SizedBox(height: 12),
            if (engine.sales.isEmpty)
              const Glass(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('No transactions yet.'),
                ),
              ),
            for (final sale in engine.sales)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Glass(
                  padding: const EdgeInsets.all(4),
                  child: ListTile(
                    leading: Icon(railIcon(sale.rail), color: green),
                    title: Text(
                      tzs(sale.amount),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      '${sale.destination}\n${sale.displayReference} · ${statusName(sale.status)}',
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => SaleScreen(engine: engine, id: sale.id),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget shift() => frame(
        'shift',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Shift summary',
                style: Theme.of(context).textTheme.headlineSmall),
            Text(
              engine.paired
                  ? 'Today · Africa/Dar_es_Salaam · Test environment'
                  : 'Current preview shift · Test environment',
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 12),
            Glass(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Merchant collections',
                    style: TextStyle(color: muted),
                  ),
                  Text(
                    tzs(engine.merchantTotal),
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Bill payments'),
                    trailing: Text(
                      tzs(engine.billTotal),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Completed payments'),
                    trailing: Text('${engine.paidCount}'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pending payments'),
                    trailing: Text('${engine.pending}'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Declined'),
                    trailing: Text('${engine.declinedCount}'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              engine.paired
                  ? 'Totals are confirmed by the shared API. Pending payments and biller collections are excluded from merchant revenue.'
                  : 'Pending payments are excluded from collections. Preview data resets on restart.',
              style: const TextStyle(color: muted, height: 1.4),
            ),
          ],
        ),
      );

  Widget settings() => frame(
        'settings',
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Terminal settings',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Glass(
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.storefront_rounded),
                    title: Text(engine.terminalLabel),
                    subtitle:
                        Text('${engine.businessName} · ${engine.outletName}'),
                  ),
                  if (engine.cashierName.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.badge_outlined),
                      title: Text(engine.cashierName),
                      subtitle: const Text('Assigned by merchant'),
                    ),
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tactile feedback'),
                    value: engine.haptics,
                    onChanged: engine.setHaptics,
                  ),
                  const Divider(),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.print_outlined),
                    title: Text('Receipt printer'),
                    subtitle: Text('Not connected'),
                  ),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.credit_card_outlined),
                    title: Text('Card reader'),
                    subtitle: Text('Not connected'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      engine.paired
                          ? Icons.cloud_done_outlined
                          : Icons.cloud_off_outlined,
                    ),
                    title: const Text('Merchant connection'),
                    subtitle: Text(
                      engine.paired
                          ? 'Shared API · Refreshes every four seconds'
                          : 'Offline preview',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  digits = '';
                  tab = 0;
                });
                engine.lock();
              },
              icon: const Icon(Icons.lock_outline),
              label: const Text('Lock terminal'),
            ),
            const SizedBox(height: 10),
            if (!engine.paired && engine.canConnect)
              OutlinedButton.icon(
                onPressed: connectMerchant,
                icon: const Icon(Icons.link),
                label: const Text('Connect merchant'),
              ),
            if (engine.paired)
              TextButton(
                onPressed: () async {
                  await engine.forgetEnrollment();
                },
                child: const Text('Forget this terminal on this browser'),
              ),
            const Text(
              'SurePesa POS 0.3 · Test mode',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      );
}

IconData railIcon(Rail rail) => switch (rail) {
      Rail.mobileMoney => Icons.smartphone_rounded,
      Rail.qr => Icons.qr_code_2_rounded,
      Rail.card => Icons.credit_card_rounded,
      Rail.bank => Icons.account_balance_rounded,
      Rail.pushBill => Icons.bolt_rounded,
    };

// Images are bundled at build time; no runtime remote logo request.
class ProviderLogo extends StatelessWidget {
  const ProviderLogo({super.key, required this.name});
  final String name;
  static const vectors = {
    'Visa': 'visa',
    'Mastercard': 'mastercard',
    'UnionPay': 'unionpay',
  };
  static const rasters = {
    'M-Pesa': 'mpesa',
    'Mixx by Yas': 'mixx',
    'Airtel Money': 'airtel',
    'HaloPesa': 'halopesa',
    'CRDB Bank': 'crdb',
  };
  @override
  Widget build(BuildContext context) {
    final svg = vectors[name];
    final png = rasters[name];
    final fallback = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        name,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: ink,
        ),
      ),
    );
    return SizedBox(
      height: 55,
      child: Center(
        child: svg != null
            ? SvgPicture.asset(
                'assets/brands/$svg.svg',
                width: 108,
                height: 48,
                fit: BoxFit.contain,
                semanticsLabel: name,
              )
            : png != null
                ? Image.asset(
                    'assets/brands/$png.png',
                    width: 108,
                    height: 52,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stackTrace) => fallback,
                  )
                : fallback,
      ),
    );
  }
}

class ConnectTerminalSheet extends StatefulWidget {
  const ConnectTerminalSheet({
    super.key,
    required this.engine,
    this.recovering = false,
    this.replacing = false,
  });
  final PosEngine engine;
  final bool recovering;
  final bool replacing;
  @override
  State<ConnectTerminalSheet> createState() => _ConnectTerminalSheetState();
}

class _ConnectTerminalSheetState extends State<ConnectTerminalSheet> {
  final code = TextEditingController(),
      pin = TextEditingController(),
      confirmation = TextEditingController();
  bool busy = false;
  bool closing = false;
  String? error;
  @override
  void dispose() {
    code.dispose();
    pin.dispose();
    confirmation.dispose();
    super.dispose();
  }

  void prepareToClose() {
    if (closing || !mounted) return;
    setState(() => closing = true);
    FocusScope.of(context).unfocus();
    code.clear();
    pin.clear();
    confirmation.clear();
  }

  void close() {
    if (busy || closing) return;
    prepareToClose();
    Navigator.pop(context);
  }

  Future<void> connect() async {
    if (busy || closing) return;
    if (!RegExp(r'^\d{6}$').hasMatch(pin.text)) {
      setState(() => error = 'Choose a six-digit terminal PIN.');
      return;
    }
    if (pin.text != confirmation.text) {
      setState(() => error = 'The PINs do not match.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.engine.pair(code.text.trim().toUpperCase(), pin.text);
      if (mounted) {
        prepareToClose();
        Navigator.pop(context);
      }
    } catch (problem) {
      if (mounted) setState(() => error = problem.toString());
    } finally {
      if (mounted && !closing) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) prepareToClose();
        },
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              22,
              12,
              22,
              MediaQuery.viewInsetsOf(context).bottom + 24,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: hairline,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.recovering
                                ? 'Reconnect this terminal'
                                : widget.replacing
                                    ? 'Connect another terminal'
                                    : 'Connect this terminal',
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: busy || closing ? null : close,
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    Text(
                      widget.recovering
                          ? 'To reset this terminal’s PIN, open Merchant → Enterprise → POS devices and choose Reconnect on this device. Enter the new code and choose a new PIN.'
                          : widget.replacing
                              ? 'In Merchant → Enterprise → POS devices, choose Connect on the new registered terminal. Enter its fresh pairing code and choose a PIN for that new terminal.'
                              : 'In your merchant dashboard, switch to Enterprise and open POS devices to create a pairing code.',
                      style: const TextStyle(color: muted, height: 1.4),
                    ),
                    if (widget.recovering || widget.replacing) ...[
                      const SizedBox(height: 10),
                      Text(
                        widget.recovering
                            ? 'Use the code for this same device. Closing this form keeps it locked. To use a different registered device, choose Connect another terminal instead.'
                            : 'The saved terminal’s PIN is not required. Its connection stays saved and locked unless this new pairing succeeds. Closing this form makes no change.',
                        style: const TextStyle(
                          color: muted,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    TextField(
                      controller: code,
                      enabled: !busy && !closing,
                      autocorrect: false,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp('[a-zA-Z0-9]')),
                        LengthLimitingTextInputFormatter(12),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Pairing code',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.link),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: pin,
                      enabled: !busy && !closing,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: InputDecoration(
                        labelText: widget.recovering
                            ? 'New six-digit terminal PIN'
                            : 'Six-digit terminal PIN',
                        border: const OutlineInputBorder(),
                        helperText:
                            'Avoid repeated digits or a counting sequence.',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: confirmation,
                      enabled: !busy && !closing,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Confirm PIN',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'This browser will remember the terminal. Use its PIN to unlock future test sessions.',
                      style: TextStyle(color: muted, fontSize: 12, height: 1.4),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error!,
                              style: const TextStyle(color: amber)),
                        ),
                      ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: busy || closing ? null : connect,
                      icon: Icon(busy ? Icons.sync : Icons.link),
                      label: Text(
                        busy
                            ? 'Connecting…'
                            : widget.recovering
                                ? 'Reconnect terminal'
                                : 'Connect terminal',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// Biller selection and lookup stay above Collect in one compact modal sheet.
class BillQuickSheet extends StatefulWidget {
  const BillQuickSheet({super.key, required this.engine});
  final PosEngine engine;
  @override
  State<BillQuickSheet> createState() => _BillQuickSheetState();
}

class _BillQuickSheetState extends State<BillQuickSheet> {
  final reference = TextEditingController(),
      variableAmount = TextEditingController();
  List<PosBiller> billers = [];
  PosBiller? selected;
  PosBillInquiry? inquiry;
  bool choosing = true, loading = true, busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    reference.dispose();
    variableAmount.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final items = await widget.engine.loadBillers();
      const priority = {
        'GOVERNMENT': 0,
        'ELECTRICITY': 1,
        'WATER': 2,
        'SCHOOL': 3,
      };
      items.sort(
        (a, b) =>
            (priority[a.category] ?? 4).compareTo(priority[b.category] ?? 4),
      );
      if (mounted) {
        setState(() {
          billers = items;
          loading = false;
        });
      }
    } catch (problem) {
      if (mounted) {
        setState(() {
          loading = false;
          error = problem.toString();
        });
      }
    }
  }

  void select(PosBiller? biller) => setState(() {
        selected = biller;
        choosing = false;
        inquiry = null;
        error = null;
        reference.clear();
        variableAmount.clear();
      });
  Future<void> lookup() async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      busy = true;
      error = null;
      inquiry = null;
    });
    try {
      final result = await widget.engine.inquireBill(
        reference.text,
        billerCode: selected?.code,
      );
      if (mounted) {
        setState(() {
          inquiry = result;
          if (result.status != 'VERIFIED') {
            error = result.failureReason ??
                'This bill cannot be paid. Check the reference.';
          }
        });
      }
    } catch (problem) {
      if (mounted) setState(() => error = problem.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int? get payableAmount {
    final bill = inquiry;
    if (bill == null || bill.status != 'VERIFIED') return null;
    final amount =
        bill.variable ? int.tryParse(variableAmount.text) : bill.amount;
    if (amount == null ||
        amount <= 0 ||
        amount > maxDemoAmount ||
        (bill.minimum != null && amount < bill.minimum!) ||
        (bill.maximum != null && amount > bill.maximum!)) {
      return null;
    }
    return amount;
  }

  IconData iconFor(String category) => switch (category) {
        'GOVERNMENT' => Icons.account_balance_outlined,
        'ELECTRICITY' => Icons.bolt_outlined,
        'WATER' => Icons.water_drop_outlined,
        'SCHOOL' => Icons.school_outlined,
        _ => Icons.receipt_long_outlined,
      };
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .86,
          ),
          child: SingleChildScrollView(
            key: const ValueKey('bill-quick-sheet'),
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              MediaQuery.viewInsetsOf(context).bottom + 22,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: hairline,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (!choosing)
                          IconButton(
                            tooltip: 'Choose another bill',
                            onPressed: busy
                                ? null
                                : () => setState(() {
                                      choosing = true;
                                      error = null;
                                      inquiry = null;
                                    }),
                            icon: const Icon(Icons.arrow_back),
                          ),
                        Expanded(
                          child: Text(
                            choosing
                                ? 'Pay bills'
                                : selected?.name ?? 'Control number',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close bill menu',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    if (choosing) ...[
                      const Text(
                        'Choose a bill, then check its reference.',
                        style: TextStyle(color: muted),
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        leading:
                            const Icon(Icons.numbers_rounded, color: green),
                        title: const Text(
                          'Control number',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle:
                            const Text('Find the institution automatically'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => select(null),
                      ),
                      const Divider(height: 12),
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.all(22),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      for (final biller in billers)
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 8),
                          leading: Icon(iconFor(biller.category), color: green),
                          title: Text(
                            biller.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(biller.referenceLabel),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => select(biller),
                        ),
                      const SizedBox(height: 12),
                      Text(
                        widget.engine.paired
                            ? 'Test billers · No real funds'
                            : 'Connect your merchant to look up and test a bill payment.',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ] else ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: reference,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(40),
                        ],
                        onChanged: (_) => setState(() {
                          inquiry = null;
                          error = null;
                        }),
                        decoration: InputDecoration(
                          labelText:
                              selected?.referenceLabel ?? 'Control number',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: busy || reference.text.trim().length < 4
                            ? null
                            : lookup,
                        icon: Icon(busy ? Icons.sync : Icons.search),
                        label: Text(busy ? 'Checking bill…' : 'Check bill'),
                      ),
                      if (inquiry?.status == 'VERIFIED') ...[
                        const SizedBox(height: 18),
                        Glass(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.verified_outlined,
                                    color: success,
                                    size: 20,
                                  ),
                                  SizedBox(width: 7),
                                  Text(
                                    'Verified test bill',
                                    style: TextStyle(
                                      color: success,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                inquiry!.biller.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800),
                              ),
                              Text(
                                inquiry!.beneficiary,
                                style: const TextStyle(fontSize: 16),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                inquiry!.description,
                                style: const TextStyle(color: muted),
                              ),
                              Text(
                                'Reference ${inquiry!.reference}',
                                style: const TextStyle(color: muted),
                              ),
                              const Divider(height: 24),
                              if (inquiry!.variable)
                                TextField(
                                  controller: variableAmount,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    LengthLimitingTextInputFormatter(8),
                                  ],
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    labelText: 'Amount (TZS)',
                                    helperText:
                                        '${tzs(inquiry!.minimum ?? 1)} – ${tzs(inquiry!.maximum ?? maxDemoAmount)}',
                                    border: const OutlineInputBorder(),
                                  ),
                                )
                              else
                                Text(
                                  tzs(inquiry!.amount!),
                                  style: const TextStyle(
                                    fontSize: 25,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: payableAmount == null
                              ? null
                              : () => Navigator.pop(
                                    context,
                                    BillSelection(inquiry!, payableAmount!),
                                  ),
                          icon: const Icon(Icons.arrow_forward),
                          label: const Text('Continue to payment'),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Paid to the biller. Excluded from merchant sales.',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ],
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error!,
                              style: const TextStyle(color: amber)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

enum CheckoutStep { method, provider, details, preparing }

class CheckoutWizard extends StatefulWidget {
  const CheckoutWizard({
    super.key,
    required this.engine,
    required this.amount,
    required this.requestKey,
    required this.onCreated,
    this.bill,
  });
  final PosEngine engine;
  final int amount;
  final String requestKey;
  final VoidCallback onCreated;
  final BillSelection? bill;
  @override
  State<CheckoutWizard> createState() => _CheckoutWizardState();
}

class _CheckoutWizardState extends State<CheckoutWizard> {
  CheckoutStep step = CheckoutStep.method;
  Rail? rail;
  String? provider;
  final phone = TextEditingController(text: '0700000001');
  Sale? sale;
  String? error;
  int generation = 0;
  bool requestInFlight = false;
  bool get phoneNeeded => rail == Rail.mobileMoney || rail == Rail.pushBill;
  bool get providerNeeded =>
      rail == Rail.mobileMoney || rail == Rail.card || rail == Rail.bank;
  bool get validPhone => RegExp(r'^070000000[1-9]$').hasMatch(phone.text);
  @override
  void dispose() {
    generation++;
    phone.dispose();
    super.dispose();
  }

  void chooseMethod(Rail choice) {
    setState(() {
      rail = choice;
      provider = null;
      error = null;
    });
    if (choice == Rail.qr) {
      prepare();
    } else {
      setState(
        () => step =
            providerNeeded ? CheckoutStep.provider : CheckoutStep.details,
      );
    }
  }

  void chooseProvider(String name) => setState(() {
        provider = name;
        step = CheckoutStep.details;
      });
  void back() {
    if (requestInFlight) return;
    generation++;
    if (step == CheckoutStep.method) {
      Navigator.pop(context);
    } else {
      setState(() {
        error = null;
        step = step == CheckoutStep.provider
            ? CheckoutStep.method
            : step == CheckoutStep.preparing && rail == Rail.qr
                ? CheckoutStep.method
                : step == CheckoutStep.preparing
                    ? CheckoutStep.details
                    : providerNeeded
                        ? CheckoutStep.provider
                        : CheckoutStep.method;
      });
    }
  }

  Future<void> prepare() async {
    if (step == CheckoutStep.preparing ||
        rail == null ||
        (phoneNeeded && !validPhone)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final capturedRail = rail!;
    final capturedProvider = provider;
    final capturedPhone = phoneNeeded ? phone.text : null;
    final attempt = ++generation;
    setState(() {
      step = CheckoutStep.preparing;
      error = null;
    });
    // A brief local transition, not a fake external authorization.
    if (!MediaQuery.disableAnimationsOf(context)) {
      await Future<void>.delayed(const Duration(milliseconds: 280));
    }
    if (!mounted ||
        generation != attempt ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => requestInFlight = true);
    try {
      final created = await widget.engine.createSale(
        key: widget.requestKey,
        amount: widget.amount,
        rail: capturedRail,
        bill: widget.bill,
        network: capturedProvider,
        testPhone: capturedPhone,
      );
      if (mounted && generation == attempt) {
        widget.onCreated();
        setState(() => sale = created);
      }
    } catch (problem) {
      if (mounted && generation == attempt) {
        setState(() => error = problem.toString());
      }
    } finally {
      if (mounted) setState(() => requestInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (sale != null) return SaleScreen(engine: widget.engine, id: sale!.id);
    final title = switch (step) {
      CheckoutStep.method => 'Payment methods',
      CheckoutStep.provider => rail == Rail.mobileMoney
          ? 'Mobile network'
          : rail == Rail.card
              ? 'Card network'
              : 'Select bank',
      CheckoutStep.details => phoneNeeded
          ? 'Customer number'
          : rail == Rail.card
              ? 'Card payment'
              : 'Bank payment',
      CheckoutStep.preparing => 'Preparing payment',
    };
    return PopScope(
      canPop: !requestInFlight,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: paper,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            tooltip: 'Back',
            onPressed: requestInFlight ? null : back,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: const Brand(),
          actions: const [SandboxTag(), SizedBox(width: 12)],
        ),
        body: PearlCanvas(
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          for (var i = 0; i < 4; i++)
                            Expanded(
                              child: Container(
                                height: 4,
                                margin: EdgeInsets.only(right: i == 3 ? 0 : 5),
                                decoration: BoxDecoration(
                                  color: i <= step.index ? green : hairline,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tzs(widget.amount),
                        style: const TextStyle(
                          color: muted,
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      if (widget.bill != null)
                        Text(
                          '${widget.bill!.inquiry.biller.name} · ${widget.bill!.inquiry.reference}',
                          style: const TextStyle(color: muted),
                        ),
                      const SizedBox(height: 16),
                      AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: KeyedSubtree(
                          key: ValueKey(step),
                          child: switch (step) {
                            CheckoutStep.method => methods(),
                            CheckoutStep.provider => providers(),
                            CheckoutStep.details => details(),
                            CheckoutStep.preparing => preparation(),
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget methods() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final choice in Rail.values)
            if (widget.bill == null || choice != Rail.pushBill)
              Reveal(
                index: choice.index,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Glass(
                    padding: const EdgeInsets.all(3),
                    child: ListTile(
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFDEBE0), duskPale],
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(railIcon(choice), color: green),
                      ),
                      title: Text(
                        railName(choice),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(switch (choice) {
                        Rail.mobileMoney => 'USSD push',
                        Rail.qr => 'QR payment',
                        Rail.card => 'Tap or insert',
                        Rail.bank => 'Banking app',
                        Rail.pushBill => 'Remote authorization',
                      }),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => chooseMethod(choice),
                    ),
                  ),
                ),
              ),
        ],
      );

  Widget providers() {
    final choices = rail == Rail.mobileMoney
        ? demoNetworks
        : rail == Rail.card
            ? cardNetworks
            : bankNetworks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          mainAxisExtent: 124,
          children: [
            for (final name in choices)
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  key: ValueKey('provider-$name'),
                  borderRadius: BorderRadius.circular(19),
                  onTap: () => chooseProvider(name),
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(color: hairline),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ProviderLogo(name: name),
                        const SizedBox(height: 8),
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Test channels · Live acceptance not enabled',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 11),
        ),
      ],
    );
  }

  Widget details() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Glass(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (provider != null) ...[
                  ProviderLogo(name: provider!),
                  const SizedBox(height: 8),
                  Text(
                    provider!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Divider(height: 25),
                ],
                if (phoneNeeded) ...[
                  TextField(
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(10),
                    ],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Phone number',
                      helperText: 'Test numbers: 0700000001–0700000009',
                      prefixIcon: const Icon(Icons.phone_outlined),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'The customer authorizes on their own phone.',
                    style: TextStyle(color: muted, height: 1.4),
                  ),
                ] else ...[
                  Icon(
                    rail == Rail.card
                        ? Icons.contactless_outlined
                        : Icons.account_balance_outlined,
                    size: 53,
                    color: green,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    rail == Rail.card
                        ? 'Tap or insert card'
                        : 'Authorize with your bank',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    rail == Rail.card
                        ? 'Card reader not connected. Do not enter card details or PINs.'
                        : 'Bank connection not enabled. No account details are needed.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: muted, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: !phoneNeeded || validPhone ? prepare : null,
            icon: const Icon(Icons.arrow_forward_rounded),
            label: const Text('Continue'),
          ),
        ],
      );

  Widget preparation() => Glass(
        child: Column(
          children: [
            const SizedBox(height: 20),
            if (error != null)
              const Icon(Icons.error_outline, size: 38, color: amber)
            else if (MediaQuery.disableAnimationsOf(context))
              const Icon(Icons.timelapse, color: green, size: 36)
            else
              const SizedBox(
                width: 38,
                height: 38,
                child:
                    CircularProgressIndicator(strokeWidth: 2.8, color: green),
              ),
            const SizedBox(height: 18),
            Text(
              error ??
                  (rail == Rail.qr ? 'Generating QR' : 'Preparing request'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'Test environment',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            if (error != null) ...[
              TextButton(
                onPressed: () {
                  setState(() => step = CheckoutStep.details);
                  prepare();
                },
                child: const Text('Retry same request'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Return to terminal'),
              ),
            ],
            const SizedBox(height: 20),
          ],
        ),
      );
}

class SaleScreen extends StatefulWidget {
  const SaleScreen({super.key, required this.engine, required this.id});
  final PosEngine engine;
  final String id;
  @override
  State<SaleScreen> createState() => _SaleScreenState();
}

class _SaleScreenState extends State<SaleScreen> {
  PosEngine get engine => widget.engine;
  String get id => widget.id;
  bool busy = false;
  String? error;
  Future<void> simulate(SaleStatus outcome) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await engine.settleSale(id, outcome);
    } catch (problem) {
      if (mounted) setState(() => error = problem.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: engine,
        builder: (context, _) {
          final sale = engine.find(id);
          if (sale == null) {
            return const Scaffold(
              body: Center(child: Text('Transaction not found')),
            );
          }
          final paid = sale.status == SaleStatus.paid;
          final pending = sale.status == SaleStatus.pending;
          final statusColor = pending
              ? amber
              : paid
                  ? success
                  : const Color(0xFFB42318);
          return Scaffold(
            appBar: AppBar(
              title: const Brand(),
              actions: const [SandboxTag(), SizedBox(width: 12)],
            ),
            body: PearlCanvas(
              child: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 450),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Glass(
                            child: Column(
                              children: [
                                Container(
                                  width: 76,
                                  height: 76,
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: .10),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: pending
                                        ? (MediaQuery.disableAnimationsOf(
                                                context)
                                            ? Icon(
                                                Icons.timelapse_rounded,
                                                color: statusColor,
                                                size: 36,
                                              )
                                            : SizedBox(
                                                width: 42,
                                                height: 42,
                                                child:
                                                    CircularProgressIndicator(
                                                  color: statusColor,
                                                  strokeWidth: 3,
                                                ),
                                              ))
                                        : PopIn(
                                            child: Icon(
                                              paid
                                                  ? Icons
                                                      .check_circle_outline_rounded
                                                  : Icons.cancel_outlined,
                                              size: 48,
                                              color: statusColor,
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  pending
                                      ? 'Awaiting authorization'
                                      : paid
                                          ? 'Payment complete'
                                          : 'Payment ${statusName(sale.status).toLowerCase()}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: statusColor,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  tzs(sale.amount),
                                  style:
                                      Theme.of(context).textTheme.headlineLarge,
                                  textAlign: TextAlign.center,
                                ),
                                Text(
                                  sale.channel,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: muted),
                                ),
                                const SizedBox(height: 12),
                                if (pending && sale.rail == Rail.qr) ...[
                                  QrImageView(
                                    data: sale.demoQr,
                                    size: 176,
                                    backgroundColor: Colors.white,
                                  ),
                                  const Text(
                                    'TEST QR · NOT PAYABLE',
                                    style: TextStyle(
                                      color: amber,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                Text(
                                  pending
                                      ? 'Test request · No provider contacted'
                                      : 'Test transaction · No real funds moved',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: muted,
                                    height: 1.45,
                                  ),
                                ),
                                const Divider(height: 28),
                                Text(
                                  sale.destination,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  sale.displayReference,
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 12,
                                  ),
                                ),
                                if (sale.shared)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text(
                                      'Recorded in your merchant dashboard',
                                      style: TextStyle(
                                        color: success,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                if (sale.billReference != null)
                                  Text(
                                    'Bill reference ${sale.billReference}',
                                    style: const TextStyle(
                                      color: muted,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (pending) ...[
                            Glass(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text(
                                    'TEST CONTROLS',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                      letterSpacing: 1.2,
                                      color: muted,
                                    ),
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    engine.paired
                                        ? 'Choose a test outcome. The server confirms the result.'
                                        : 'Choose an authorization outcome.',
                                  ),
                                  if (error != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        error!,
                                        style: const TextStyle(color: amber),
                                      ),
                                    ),
                                  if (!engine.active)
                                    const Text(
                                      'Terminal session ended. Return and unlock to continue.',
                                      style: TextStyle(color: amber),
                                    ),
                                  const SizedBox(height: 10),
                                  FilledButton.icon(
                                    onPressed: engine.active && !busy
                                        ? () => simulate(SaleStatus.paid)
                                        : null,
                                    icon: const Icon(Icons.check_rounded),
                                    label: Text(
                                      busy
                                          ? 'Confirming with server…'
                                          : 'Simulate approval',
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: engine.active && !busy
                                        ? () => simulate(SaleStatus.declined)
                                        : null,
                                    child: const Text('Simulate decline'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed:
                                  busy ? null : () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_forward_rounded),
                              label: const Text('Keep pending · Next customer'),
                            ),
                          ] else ...[
                            if (paid)
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: sale.receipt),
                                  );
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Test receipt copied. Not proof of payment.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.receipt_long_rounded),
                                label: const Text('Copy receipt'),
                              ),
                            if (paid)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  'Receipt printer not connected.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ),
                            FilledButton.icon(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Done'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

/// A small green dot that softly pulses while the terminal is live.
class _LiveDot extends StatefulWidget {
  const _LiveDot();
  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!loopMotion(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 12,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 7 + 5 * _c.value,
                height: 7 + 5 * _c.value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: success.withValues(alpha: .35 * (1 - _c.value)),
                ),
              ),
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: success,
                ),
              ),
            ],
          ),
        ),
      );
}
