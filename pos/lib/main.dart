import 'dart:ui' show ImageFilter, FontFeature;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'pos_engine.dart';

// Warm pearl, graphite and restrained iridescent accents.
const ink = Color(0xFF252D2C);
const deep = Color(0xFF232C30);
const mint = Color(0xFFE5EDD9);
const green = Color(0xFF326753);
const paper = Color(0xFFF5F3EE);
const muted = Color(0xFF626C68);
const amber = Color(0xFF8B5A28);
const champagne = Color(0xFFE8D5B5);
const lilac = Color(0xFFD9D8F2);
const hairline = Color(0xFFE1E1DB);

void main() => runApp(const SurePesaPos());

class SurePesaPos extends StatefulWidget {
  const SurePesaPos({super.key});
  @override
  State<SurePesaPos> createState() => _SurePesaPosState();
}

class _SurePesaPosState extends State<SurePesaPos> {
  final engine = PosEngine();
  @override
  void dispose() { engine.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SurePesa POS',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: green, surface: paper),
      scaffoldBackgroundColor: paper,
      textTheme: const TextTheme(
        headlineLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -1.4, fontFeatures: [FontFeature.tabularFigures()]),
        headlineSmall: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.6),
        titleLarge: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.3),
        titleMedium: TextStyle(fontWeight: FontWeight.w700),
      ).apply(bodyColor: ink, displayColor: ink),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: green, foregroundColor: Colors.white,
        minimumSize: const Size(0, 52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      )),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFFFDFCF9), indicatorColor: mint, height: 66,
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
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 36, height: 36, decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [champagne, mint, lilac]),
    ), child: const Icon(Icons.bolt_rounded, color: deep, size: 26)),
    const SizedBox(width: 9),
    Text('surepesa', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900,
      letterSpacing: -1.3, color: light ? Colors.white : ink)),
    const SizedBox(width: 5),
    Text('POS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.8,
      color: light ? mint : green)),
  ]));
}

class PearlCanvas extends StatelessWidget {
  const PearlCanvas({super.key, required this.child, this.dark = false});
  final Widget child;
  final bool dark;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(gradient: LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: dark
        ? const [Color(0xFF20292D), Color(0xFF34423E), Color(0xFF292D39)]
        : const [Color(0xFFF1EEE7), Color(0xFFFAF9F6), Color(0xFFEBEDF3)],
    )),
    child: Stack(fit: StackFit.expand, children: [
      Positioned(top: -110, right: -90, child: IgnorePointer(child: Container(
        width: 320, height: 320, decoration: BoxDecoration(shape: BoxShape.circle,
          gradient: RadialGradient(colors: [lilac.withValues(alpha: dark ? .16 : .65), Colors.transparent])),
      ))),
      Positioned(bottom: -125, left: -70, child: IgnorePointer(child: Container(
        width: 320, height: 320, decoration: BoxDecoration(shape: BoxShape.circle,
          gradient: RadialGradient(colors: [champagne.withValues(alpha: dark ? .12 : .55), Colors.transparent])),
      ))),
      child,
    ]),
  );
}

class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.dark = false, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final bool dark;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(23),
    child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
      child: Container(width: double.infinity, padding: padding,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: dark ? [Colors.white.withValues(alpha: .13), Colors.white.withValues(alpha: .055)]
              : [Colors.white.withValues(alpha: .91), Colors.white.withValues(alpha: .58)]),
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: dark ? Colors.white.withValues(alpha: .20) : Colors.white),
        ), child: child)),
  );
}

class SandboxTag extends StatelessWidget {
  const SandboxTag({super.key, this.light = false});
  final bool light;
  @override
  Widget build(BuildContext context) => Semantics(label: 'Test mode. No real payments.', child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(color: light ? Colors.white.withValues(alpha: .13) : const Color(0xFFF1E6D3),
      borderRadius: BorderRadius.circular(18)),
    child: Text('TEST MODE', style: TextStyle(color: light ? mint : amber,
      fontSize: 9, letterSpacing: .6, fontWeight: FontWeight.w800)),
  ));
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
  int attempt = 0;
  bool opening = false;
  String terminalPin = '';
  String? pinError;
  PosEngine get engine => widget.engine;
  int get amount => int.tryParse(digits) ?? 0;

  void tactile() { if (engine.haptics) HapticFeedback.selectionClick(); }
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
        if (terminalPin.isNotEmpty) terminalPin = terminalPin.substring(0, terminalPin.length - 1);
      } else if (terminalPin.length < 6) {
        terminalPin += key;
      }
    });
  }

  void unlockTerminal() {
    final unlocked = engine.unlock(terminalPin);
    setState(() {
      terminalPin = '';
      pinError = unlocked ? null : 'Incorrect PIN. Try again.';
    });
  }

  Future<void> openCheckout({String? bill}) async {
    if (opening || !engine.active || (bill == null && amount == 0)) return;
    opening = true;
    tactile();
    final saleAmount = bill == null ? amount : demoBills[bill]!;
    final key = 'terminal-session-${++attempt}';
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CheckoutWizard(
        engine: engine, amount: saleAmount, bill: bill, requestKey: key,
        onCreated: () { if (mounted) setState(() => digits = ''); },
      )));
    } finally { opening = false; }
  }

  Future<void> openBills() async {
    if (opening || !engine.active) return;
    opening = true;
    String? bill;
    try {
      bill = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const BillPicker()));
    } finally { opening = false; }
    if (mounted && bill != null) await openCheckout(bill: bill);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: engine, builder: (context, _) {
    if (!engine.active) return activation();
    return Scaffold(
      appBar: AppBar(backgroundColor: paper, surfaceTintColor: Colors.transparent,
        title: const Brand(), actions: [const SandboxTag(), const SizedBox(width: 10),
          IconButton(tooltip: 'Lock terminal', onPressed: () { setState(() { digits = ''; tab = 0; }); engine.lock(); },
            icon: const Icon(Icons.lock_outline_rounded))]),
      body: PearlCanvas(child: SafeArea(top: false, child: AnimatedSwitcher(duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
        child: tab == 0 ? collect() : tab == 1 ? activity() : tab == 2 ? shift() : settings()))),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) { tactile(); setState(() => tab = i); },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: 'Collect'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Activity'),
          NavigationDestination(icon: Icon(Icons.bar_chart_rounded), label: 'Shift'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  });

  Widget frame(String id, Widget child) => SingleChildScrollView(
    key: ValueKey(id), padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child)),
  );

  Widget activation() => Scaffold(
    backgroundColor: deep,
    body: PearlCanvas(dark: true, child: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 350),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [Expanded(child: Brand(light: true)), SizedBox(width: 8), SandboxTag(light: true)]),
          const SizedBox(height: 22),
          Glass(dark: true, padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.lock_outline_rounded, color: mint, size: 38),
              const SizedBox(height: 9),
              Text(engine.hasDemoPin ? 'Welcome back' : 'Set terminal PIN',
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white,
                  fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: -.7)),
              const SizedBox(height: 5),
              const Text('Mikocheni · Till 01',
                textAlign: TextAlign.center, style: TextStyle(color: mint, fontSize: 12)),
              const SizedBox(height: 12),
              Text(engine.hasDemoPin ? 'Enter your six-digit PIN.'
                : 'Choose a six-digit test PIN.',
                textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB7D3C5), fontSize: 12, height: 1.35)),
              const SizedBox(height: 12),
              Semantics(label: '${terminalPin.length} of 6 digits entered', child: Row(
                mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < 6; i++) Container(width: 14, height: 14,
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(shape: BoxShape.circle,
                    color: i < terminalPin.length ? mint : Colors.transparent,
                    border: Border.all(color: mint.withValues(alpha: .8)))),
              ])),
              const SizedBox(height: 8),
              if (pinError != null) Text(pinError!, textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFFFC7A9), fontSize: 12)),
              const SizedBox(height: 8),
              GridView.count(crossAxisCount: 3, shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 6, crossAxisSpacing: 6, mainAxisExtent: 49,
                children: [
                  for (final key in ['1','2','3','4','5','6','7','8','9','','0','back'])
                    if (key.isEmpty) const SizedBox.shrink() else
                    Material(color: Colors.white.withValues(alpha: .08), borderRadius: BorderRadius.circular(13),
                      child: InkWell(key: ValueKey('pin-$key'), borderRadius: BorderRadius.circular(13),
                        onTap: () => pinTap(key), child: Center(child: key == 'back'
                          ? const Icon(Icons.backspace_outlined, color: Colors.white, size: 21)
                          : Text(key, style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700))))),
                ]),
              const SizedBox(height: 13),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: mint, foregroundColor: deep),
                onPressed: terminalPin.length == 6 ? unlockTerminal : null,
                icon: const Icon(Icons.lock_open_rounded),
                label: Text(engine.hasDemoPin ? 'Unlock terminal' : 'Activate terminal')),
            ])),
          const SizedBox(height: 13),
          const Text('Test environment · No real funds.\nUse a test PIN only. Session data resets on restart.',
            textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFB7D3C5), fontSize: 11, height: 1.4)),
        ])),
    )))),
  );

  Widget collect() => frame('collect', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('TERMINAL 01', style: TextStyle(fontSize: 10, color: muted, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
        Text('Mikocheni', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -.5)),
      ])),
      Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: mint, borderRadius: BorderRadius.circular(20)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, color: green, size: 7), SizedBox(width: 5),
          Text('Ready', style: TextStyle(color: green, fontSize: 11, fontWeight: FontWeight.w700)),
        ])),
    ]),
    const SizedBox(height: 14),
    if (engine.pending > 0) Padding(padding: const EdgeInsets.only(bottom: 10),
      child: OutlinedButton.icon(onPressed: () => setState(() => tab = 1),
        icon: const Icon(Icons.timelapse_rounded), label: Text('${engine.pending} pending payments'))),
    amountCard(),
    const SizedBox(height: 12),
    FilledButton.icon(onPressed: amount > 0 ? () => openCheckout() : null,
      icon: const Icon(Icons.arrow_forward_rounded), label: const Text('Continue')),
    const SizedBox(height: 10),
    OutlinedButton.icon(onPressed: openBills,
      icon: const Icon(Icons.receipt_long_outlined), label: const Text('Pay bills')),
  ]));

  Widget amountCard() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Container(
      padding: const EdgeInsets.fromLTRB(20, 17, 20, 21),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(25),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [deep, Color(0xFF364340), Color(0xFF343743)]),
        boxShadow: const [BoxShadow(color: Color(0x22242D2C), blurRadius: 18, offset: Offset(0, 7))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Text('NEW PAYMENT', style: TextStyle(color: champagne, fontWeight: FontWeight.w700, letterSpacing: 1.2, fontSize: 10)),
          Spacer(), Icon(Icons.point_of_sale_rounded, color: mint, size: 22),
        ]),
        const SizedBox(height: 12),
        const Text('Amount to collect', style: TextStyle(color: Color(0xFFCAD3CC), fontSize: 13)),
        const SizedBox(height: 6),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(tzs(amount), style: const TextStyle(color: Colors.white, fontSize: 43,
            fontWeight: FontWeight.w700, letterSpacing: -1.8, fontFeatures: [FontFeature.tabularFigures()]))),
      ]),
    ),
    const SizedBox(height: 12),
    Glass(padding: const EdgeInsets.all(9), child: GridView.count(
      crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 6, crossAxisSpacing: 6, mainAxisExtent: 48,
      children: [for (final key in ['1','2','3','4','5','6','7','8','9','clear','0','back'])
        Material(color: key == 'clear' || key == 'back' ? const Color(0xFFE8E9E3) : const Color(0xFFFDFCF9),
          borderRadius: BorderRadius.circular(13),
          child: InkWell(borderRadius: BorderRadius.circular(13), onTap: () => keyTap(key),
            child: Semantics(button: true, label: key == 'back' ? 'Delete digit' : key == 'clear' ? 'Clear amount' : key,
              child: Center(child: key == 'back' ? const Icon(Icons.backspace_outlined, color: ink, size: 21)
                : Text(key == 'clear' ? 'AC' : key, style: TextStyle(color: ink,
                  fontSize: key == 'clear' ? 13 : 24, fontWeight: FontWeight.w600))))))]),
    ),
  ]);

  Widget activity() => frame('activity', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Terminal activity', style: Theme.of(context).textTheme.headlineSmall),
    const Text('Current session · Latest first', style: TextStyle(color: muted)),
    const SizedBox(height: 12),
    if (engine.sales.isEmpty) const Glass(child: Padding(padding: EdgeInsets.all(18), child: Text('No transactions yet.'))),
    for (final sale in engine.sales)
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Glass(padding: const EdgeInsets.all(4), child: ListTile(
        leading: Icon(railIcon(sale.rail), color: green), title: Text(tzs(sale.amount), style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('${sale.destination}\n${sale.id} · ${statusName(sale.status)}'),
        isThreeLine: true, trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SaleScreen(engine: engine, id: sale.id))),
      ))),
  ]));

  Widget shift() => frame('shift', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Shift summary', style: Theme.of(context).textTheme.headlineSmall),
    const Text('Current shift · Test environment', style: TextStyle(color: muted)),
    const SizedBox(height: 12),
    Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Merchant collections', style: TextStyle(color: muted)),
      Text(tzs(engine.merchantTotal), style: Theme.of(context).textTheme.headlineLarge),
      const Divider(),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Bill payments'), trailing: Text(tzs(engine.billTotal), style: const TextStyle(fontWeight: FontWeight.w800))),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Completed payments'), trailing: Text('${engine.paidCount}')),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Pending payments'), trailing: Text('${engine.pending}')),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Declined'), trailing: Text('${engine.sales.where((s) => s.status == SaleStatus.declined).length}')),
    ])),
    const SizedBox(height: 12),
    const Text('Pending payments are excluded from collections. Session data resets on restart.', style: TextStyle(color: muted, height: 1.4)),
  ]));

  Widget settings() => frame('settings', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Terminal settings', style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 12),
    Glass(child: Column(children: [
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.storefront_rounded), title: Text('Terminal 01'), subtitle: Text('Mikocheni · Till 01')),
      const Divider(),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tactile feedback'), value: engine.haptics, onChanged: engine.setHaptics),
      const Divider(),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.print_outlined), title: Text('Receipt printer'), subtitle: Text('Not connected')),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.credit_card_outlined), title: Text('Card reader'), subtitle: Text('Not connected')),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.cloud_off_outlined), title: Text('Merchant connection'), subtitle: Text('Not connected')),
    ])),
    const SizedBox(height: 12),
    OutlinedButton.icon(onPressed: () { setState(() { digits = ''; tab = 0; }); engine.lock(); },
      icon: const Icon(Icons.lock_outline), label: const Text('Lock terminal')),
    const SizedBox(height: 10),
    const Text('SurePesa POS 0.2 · Test mode', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
  ]));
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
  static const vectors = {'Visa':'visa', 'Mastercard':'mastercard', 'UnionPay':'unionpay'};
  static const rasters = {'M-Pesa':'mpesa', 'Mixx by Yas':'mixx', 'Airtel Money':'airtel', 'HaloPesa':'halopesa', 'CRDB Bank':'crdb'};
  @override
  Widget build(BuildContext context) {
    final svg = vectors[name];
    final png = rasters[name];
    final fallback = FittedBox(fit: BoxFit.scaleDown, child: Text(name,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ink)));
    return SizedBox(height: 55, child: Center(
      child: svg != null ? SvgPicture.asset('assets/brands/$svg.svg', width: 108, height: 48,
        fit: BoxFit.contain, semanticsLabel: name)
        : png != null ? Image.asset('assets/brands/$png.png', width: 108, height: 52,
          fit: BoxFit.contain, errorBuilder: (_, error, stackTrace) => fallback)
        : fallback,
    ));
  }
}

class BillPicker extends StatelessWidget {
  const BillPicker({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pay bills'), actions: const [SandboxTag(), SizedBox(width: 12)]),
    body: PearlCanvas(child: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      Text('Select biller', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      const Text('Sample bill references', style: TextStyle(color: muted)),
      const SizedBox(height: 14),
      for (final entry in demoBills.entries) Padding(padding: const EdgeInsets.only(bottom: 9),
        child: Glass(padding: const EdgeInsets.all(4), child: ListTile(
          leading: const Icon(Icons.receipt_long_rounded, color: green),
          title: Text(entry.key), subtitle: Text(tzs(entry.value)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.pop(context, entry.key),
        ))),
    ]))),
  );
}

enum CheckoutStep { method, provider, details, preparing }

class CheckoutWizard extends StatefulWidget {
  const CheckoutWizard({super.key, required this.engine, required this.amount, required this.requestKey,
    required this.onCreated, this.bill});
  final PosEngine engine;
  final int amount;
  final String requestKey;
  final VoidCallback onCreated;
  final String? bill;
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
  bool get phoneNeeded => rail == Rail.mobileMoney || rail == Rail.pushBill;
  bool get providerNeeded => rail == Rail.mobileMoney || rail == Rail.card || rail == Rail.bank;
  bool get validPhone => RegExp(r'^070000000[1-9]$').hasMatch(phone.text);
  @override
  void dispose() { generation++; phone.dispose(); super.dispose(); }

  void chooseMethod(Rail choice) {
    setState(() { rail = choice; provider = null; error = null; });
    if (choice == Rail.qr) {
      prepare();
    } else {
      setState(() => step = providerNeeded ? CheckoutStep.provider : CheckoutStep.details);
    }
  }
  void chooseProvider(String name) => setState(() { provider = name; step = CheckoutStep.details; });
  void back() {
    generation++;
    if (step == CheckoutStep.method) {
      Navigator.pop(context);
    } else {
      setState(() {
        error = null;
        step = step == CheckoutStep.provider ? CheckoutStep.method
          : step == CheckoutStep.preparing && rail == Rail.qr ? CheckoutStep.method
          : step == CheckoutStep.preparing ? CheckoutStep.details
          : providerNeeded ? CheckoutStep.provider : CheckoutStep.method;
      });
    }
  }

  Future<void> prepare() async {
    if (step == CheckoutStep.preparing || rail == null || (phoneNeeded && !validPhone)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final capturedRail = rail!;
    final capturedProvider = provider;
    final capturedPhone = phoneNeeded ? phone.text : null;
    final attempt = ++generation;
    setState(() { step = CheckoutStep.preparing; error = null; });
    // A brief local transition, not a fake external authorization.
    if (!MediaQuery.disableAnimationsOf(context)) {
      await Future<void>.delayed(const Duration(milliseconds: 280));
    }
    if (!mounted || generation != attempt || ModalRoute.of(context)?.isCurrent != true) return;
    try {
      final created = widget.engine.start(key: widget.requestKey, amount: widget.amount,
        rail: capturedRail, purpose: widget.bill == null ? SalePurpose.merchant : SalePurpose.bill,
        bill: widget.bill, network: capturedProvider, testPhone: capturedPhone);
      widget.onCreated();
      if (mounted) setState(() => sale = created);
    } catch (_) {
      if (mounted) setState(() => error = 'Unable to prepare payment');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (sale != null) return SaleScreen(engine: widget.engine, id: sale!.id);
    final title = switch (step) {
      CheckoutStep.method => 'Payment methods',
      CheckoutStep.provider => rail == Rail.mobileMoney ? 'Mobile network' : rail == Rail.card ? 'Card network' : 'Select bank',
      CheckoutStep.details => phoneNeeded ? 'Customer number' : rail == Rail.card ? 'Card payment' : 'Bank payment',
      CheckoutStep.preparing => 'Preparing payment',
    };
    return Scaffold(
      appBar: AppBar(backgroundColor: paper, surfaceTintColor: Colors.transparent,
        leading: IconButton(tooltip: 'Back', onPressed: back, icon: const Icon(Icons.arrow_back_rounded)),
        title: const Brand(), actions: const [SandboxTag(), SizedBox(width: 12)]),
      body: PearlCanvas(child: SafeArea(top: false, child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [for (var i = 0; i < 4; i++) Expanded(child: Container(
                height: 4, margin: EdgeInsets.only(right: i == 3 ? 0 : 5),
                decoration: BoxDecoration(color: i <= step.index ? green : hairline, borderRadius: BorderRadius.circular(8))))]),
              const SizedBox(height: 18),
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 5),
              Text(tzs(widget.amount), style: const TextStyle(color: muted, fontWeight: FontWeight.w600, fontSize: 16)),
              if (widget.bill != null) Text(widget.bill!, style: const TextStyle(color: muted)),
              const SizedBox(height: 16),
              AnimatedSwitcher(duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
                child: KeyedSubtree(key: ValueKey(step), child: switch (step) {
                  CheckoutStep.method => methods(),
                  CheckoutStep.provider => providers(),
                  CheckoutStep.details => details(),
                  CheckoutStep.preparing => preparation(),
                })),
            ]),
          ),
        ),
      ))),
    );
  }

  Widget methods() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final choice in Rail.values)
      if (widget.bill == null || choice != Rail.pushBill)
        Padding(padding: const EdgeInsets.only(bottom: 9), child: Glass(padding: const EdgeInsets.all(3),
          child: ListTile(
            leading: Container(width: 44, height: 44, decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFFE8EEDC), Color(0xFFEBE9F8)]),
              borderRadius: BorderRadius.circular(14)), child: Icon(railIcon(choice), color: green)),
            title: Text(railName(choice), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(switch (choice) {
              Rail.mobileMoney => 'USSD push', Rail.qr => 'QR payment', Rail.card => 'Tap or insert',
              Rail.bank => 'Banking app', Rail.pushBill => 'Remote authorization',
            }),
            trailing: const Icon(Icons.chevron_right_rounded), onTap: () => chooseMethod(choice),
          ))),
  ]);

  Widget providers() {
    final choices = rail == Rail.mobileMoney ? demoNetworks : rail == Rail.card ? cardNetworks : bankNetworks;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 10, mainAxisSpacing: 10, mainAxisExtent: 124,
        children: [for (final name in choices)
          Material(color: const Color(0xFFFDFCF9), borderRadius: BorderRadius.circular(19),
            child: InkWell(key: ValueKey('provider-$name'), borderRadius: BorderRadius.circular(19),
              onTap: () => chooseProvider(name), child: Container(padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(19), border: Border.all(color: hairline)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ProviderLogo(name: name), const SizedBox(height: 8),
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                ])))),
        ]),
      const SizedBox(height: 12),
      const Text('Test channels · Live acceptance not enabled', textAlign: TextAlign.center,
        style: TextStyle(color: muted, fontSize: 11)),
    ]);
  }

  Widget details() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (provider != null) ...[
        ProviderLogo(name: provider!), const SizedBox(height: 8),
        Text(provider!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
        const Divider(height: 25),
      ],
      if (phoneNeeded) ...[
        TextField(controller: phone, keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Phone number', helperText: 'Test numbers: 0700000001–0700000009',
            prefixIcon: const Icon(Icons.phone_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)))),
        const SizedBox(height: 12),
        const Text('The customer authorizes on their own phone.', style: TextStyle(color: muted, height: 1.4)),
      ] else ...[
        Icon(rail == Rail.card ? Icons.contactless_outlined : Icons.account_balance_outlined, size: 53, color: green),
        const SizedBox(height: 10),
        Text(rail == Rail.card ? 'Tap or insert card' : 'Authorize with your bank',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 7),
        Text(rail == Rail.card ? 'Card reader not connected. Do not enter card details or PINs.'
          : 'Bank connection not enabled. No account details are needed.',
          textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.4)),
      ],
    ])),
    const SizedBox(height: 14),
    FilledButton.icon(onPressed: !phoneNeeded || validPhone ? prepare : null,
      icon: const Icon(Icons.arrow_forward_rounded), label: const Text('Continue')),
  ]);

  Widget preparation() => Glass(child: Column(children: [
    const SizedBox(height: 20),
    if (error != null) const Icon(Icons.error_outline, size: 38, color: amber)
    else if (MediaQuery.disableAnimationsOf(context)) const Icon(Icons.timelapse, color: green, size: 36)
    else const SizedBox(width: 38, height: 38, child: CircularProgressIndicator(strokeWidth: 2.8, color: green)),
    const SizedBox(height: 18),
    Text(error ?? (rail == Rail.qr ? 'Generating QR' : 'Preparing request'),
      textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
    const SizedBox(height: 8),
    const Text('Test environment', style: TextStyle(color: muted, fontSize: 12)),
    if (error != null) TextButton(onPressed: back, child: const Text('Return')),
    const SizedBox(height: 20),
  ]));
}

class SaleScreen extends StatelessWidget {
  const SaleScreen({super.key, required this.engine, required this.id});
  final PosEngine engine;
  final String id;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: engine, builder: (context, _) {
    final sale = engine.find(id);
    if (sale == null) return const Scaffold(body: Center(child: Text('Transaction not found')));
    final paid = sale.status == SaleStatus.paid;
    final pending = sale.status == SaleStatus.pending;
    final statusColor = pending ? amber : paid ? green : const Color(0xFFB33A32);
    return Scaffold(
      appBar: AppBar(title: const Brand(), actions: const [SandboxTag(), SizedBox(width: 12)]),
      body: PearlCanvas(child: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(18), child: Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 450), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Glass(child: Column(children: [
            Container(width: 76, height: 76, decoration: BoxDecoration(color: statusColor.withValues(alpha: .10), shape: BoxShape.circle),
              child: Center(child: pending
                ? (MediaQuery.disableAnimationsOf(context) ? Icon(Icons.timelapse_rounded, color: statusColor, size: 36)
                  : SizedBox(width: 42, height: 42, child: CircularProgressIndicator(color: statusColor, strokeWidth: 3)))
                : Icon(paid ? Icons.check_circle_outline_rounded : Icons.cancel_outlined, size: 48, color: statusColor))),
            const SizedBox(height: 12),
            Text(pending ? 'Awaiting authorization' : paid ? 'Payment complete' : 'Payment declined',
              textAlign: TextAlign.center, style: TextStyle(color: statusColor, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            Text(tzs(sale.amount), style: Theme.of(context).textTheme.headlineLarge, textAlign: TextAlign.center),
            Text(sale.channel, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
            const SizedBox(height: 12),
            if (pending && sale.rail == Rail.qr) ...[
              QrImageView(data: sale.demoQr, size: 176, backgroundColor: Colors.white),
              const Text('TEST QR · NOT PAYABLE', style: TextStyle(color: amber, fontSize: 11, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
            ],
            Text(pending ? 'Test request · No provider contacted' : 'Test transaction · No real funds moved',
              textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.45)),
            const Divider(height: 28),
            Text(sale.destination, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(sale.id, style: const TextStyle(color: muted, fontSize: 12)),
          ])),
          const SizedBox(height: 14),
          if (pending) ...[
            Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('TEST CONTROLS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.2, color: muted)),
              const SizedBox(height: 7),
              const Text('Choose an authorization outcome.'),
              const SizedBox(height: 10),
              FilledButton.icon(onPressed: engine.active ? () => engine.resolve(id, SaleStatus.paid) : null,
                icon: const Icon(Icons.check_rounded), label: const Text('Simulate approval')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: engine.active ? () => engine.resolve(id, SaleStatus.declined) : null, child: const Text('Simulate decline')),
            ])), const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Keep pending · Next customer')),
          ] else ...[
            if (paid) OutlinedButton.icon(onPressed: () async {
              await Clipboard.setData(ClipboardData(text: sale.receipt));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Test receipt copied. Not proof of payment.')));
            }, icon: const Icon(Icons.receipt_long_rounded), label: const Text('Copy receipt')),
            if (paid) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Receipt printer not connected.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12))),
            FilledButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.add_rounded), label: const Text('Done')),
          ],
        ])))))));
  });
}
