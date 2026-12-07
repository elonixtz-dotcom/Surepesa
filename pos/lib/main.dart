import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'pos_engine.dart';

const ink = Color(0xFF102A2B);
const deep = Color(0xFF0A2529);
const mint = Color(0xFFCEF6DE);
const green = Color(0xFF176650);
const paper = Color(0xFFF0F6F2);
const muted = Color(0xFF53716B);
const amber = Color(0xFF956118);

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
        headlineLarge: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -1.5),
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
        backgroundColor: Colors.white, indicatorColor: mint, height: 69,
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
      gradient: const LinearGradient(colors: [Color(0xFF8CF0B4), Color(0xFF43B99A)]),
    ), child: const Icon(Icons.bolt_rounded, color: deep, size: 26)),
    const SizedBox(width: 9),
    Text('surepesa', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900,
      letterSpacing: -1.3, color: light ? Colors.white : ink)),
    const SizedBox(width: 5),
    Text('POS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.8,
      color: light ? mint : green)),
  ]));
}

class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.dark = false, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final bool dark;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(23),
    child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8), child: Container(
      width: double.infinity, padding: padding,
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: .09) : Colors.white.withValues(alpha: .82),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: dark ? Colors.white.withValues(alpha: .16) : const Color(0xFFDCE8E1)),
      ), child: child,
    )),
  );
}

class SandboxTag extends StatelessWidget {
  const SandboxTag({super.key, this.light = false});
  final bool light;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(color: light ? const Color(0xFF32514B) : const Color(0xFFF6E9D0),
      borderRadius: BorderRadius.circular(20)),
    child: Text('DEMO ONLY', style: TextStyle(color: light ? mint : amber,
      fontSize: 10, letterSpacing: .8, fontWeight: FontWeight.w800)),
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
      pinError = unlocked ? null : 'Incorrect demo PIN. Try again.';
    });
  }

  Future<void> openMethod(Rail rail, {String? bill}) async {
    if (opening || !engine.active || (bill == null && amount == 0)) return;
    opening = true;
    tactile();
    final saleAmount = bill == null ? amount : demoBills[bill]!;
    try {
      // QR needs no extra customer input or confirmation screen.
      // It creates only a non-payable sample request, never a real charge.
      final details = rail == Rail.qr ? const MethodDetails() : await showModalBottomSheet<MethodDetails>(
        context: context, isScrollControlled: true, showDragHandle: true,
        backgroundColor: paper,
        builder: (_) => MethodSheet(rail: rail, amount: saleAmount, bill: bill),
      );
      if (!mounted || details == null || !engine.active) return;
      final sale = engine.start(key: 'terminal-session-${++attempt}', amount: saleAmount, rail: rail,
        purpose: bill == null ? SalePurpose.merchant : SalePurpose.bill, bill: bill,
        network: details.network, testPhone: details.phone);
      setState(() => digits = '');
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SaleScreen(engine: engine, id: sale.id)));
    } on Object catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start demo payment. Check the details and retry.')));
    } finally { opening = false; }
  }

  Future<void> openBills() async {
    if (opening || !engine.active) return;
    final bill = await showModalBottomSheet<String>(
      context: context, showDragHandle: true, backgroundColor: paper,
      builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pay a bill', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          const Text('Choose a verified sample bill. No real control number is requested.', style: TextStyle(color: muted)),
          const SizedBox(height: 12),
          for (final entry in demoBills.entries)
            Card(child: ListTile(leading: const Icon(Icons.receipt_long_rounded), title: Text(entry.key),
              subtitle: Text(tzs(entry.value)), trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(context, entry.key))),
        ]))),
    );
    if (!mounted || bill == null) return;
    final rail = await showModalBottomSheet<Rail>(
      context: context, showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(bill, style: Theme.of(context).textTheme.titleLarge), Text(tzs(demoBills[bill]!)),
          for (final rail in [Rail.mobileMoney, Rail.qr, Rail.bank, Rail.card])
            ListTile(leading: Icon(railIcon(rail)), title: Text(railName(rail)),
              onTap: () => Navigator.pop(context, rail)),
        ]))),
    );
    if (mounted && rail != null) await openMethod(rail, bill: bill);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: engine, builder: (context, _) {
    if (!engine.active) return activation();
    return Scaffold(
      appBar: AppBar(backgroundColor: paper, surfaceTintColor: Colors.transparent,
        title: const Brand(), actions: [const SandboxTag(), const SizedBox(width: 10),
          IconButton(tooltip: 'Lock terminal', onPressed: () { setState(() { digits = ''; tab = 0; }); engine.lock(); },
            icon: const Icon(Icons.lock_outline_rounded))]),
      body: SafeArea(top: false, child: AnimatedSwitcher(duration: const Duration(milliseconds: 160),
        child: tab == 0 ? collect() : tab == 1 ? activity() : tab == 2 ? shift() : settings())),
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
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 850), child: child)),
  );

  Widget activation() => Scaffold(
    backgroundColor: deep,
    body: SafeArea(child: Center(child: SingleChildScrollView(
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
              const Text('Mikocheni · Demo Store · Till 01',
                textAlign: TextAlign.center, style: TextStyle(color: mint, fontSize: 12)),
              const SizedBox(height: 12),
              Text(engine.hasDemoPin ? 'Enter your six-digit demo PIN.'
                : 'Choose six digits for this demo session. Do not use a real PIN.',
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
                label: Text(engine.hasDemoPin ? 'Unlock terminal' : 'Activate demo terminal')),
            ])),
          const SizedBox(height: 13),
          const Text('Offline demonstration only. PIN and data reset when the app restarts. No real accounts, funds or device enrollment.',
            textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFB7D3C5), fontSize: 11, height: 1.4)),
        ])),
    ))),
  );

  Widget collect() => frame('collect', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('DEMO STORE', style: TextStyle(fontSize: 10, color: muted, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
        Text('Mikocheni · Till 01', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
      ])),
      const Icon(Icons.circle, color: green, size: 9), const SizedBox(width: 6),
      const Text('Demo ready', style: TextStyle(color: green, fontSize: 12, fontWeight: FontWeight.w700)),
    ]),
    const SizedBox(height: 12),
    if (engine.pending > 0) Padding(padding: const EdgeInsets.only(bottom: 10),
      child: OutlinedButton.icon(onPressed: () => setState(() => tab = 1),
        icon: const Icon(Icons.timelapse_rounded), label: Text('${engine.pending} pending · View activity'))),
    LayoutBuilder(builder: (context, constraints) {
      final keypad = amountCard();
      final methods = methodsCard();
      return constraints.maxWidth >= 700
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: keypad), const SizedBox(width: 14), Expanded(child: methods)])
          : Column(children: [keypad, const SizedBox(height: 12), methods]);
    }),
  ]));

  Widget amountCard() => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(26),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [deep, Color(0xFF194B41), Color(0xFF23604E)]),
      boxShadow: const [BoxShadow(color: Color(0x25102A2B), blurRadius: 22, offset: Offset(0, 8))]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [const Text('NEW PAYMENT', style: TextStyle(color: mint, fontWeight: FontWeight.w800, letterSpacing: 1.4, fontSize: 10)),
        const Spacer(), TextButton(onPressed: () => keyTap('clear'), child: const Text('Clear', style: TextStyle(color: mint)))]),
      const Text('Amount to collect', style: TextStyle(color: Color(0xFFB7D3C5), fontSize: 13)),
      const SizedBox(height: 5),
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
        child: Text(tzs(amount), style: const TextStyle(color: Colors.white, fontSize: 43,
          fontWeight: FontWeight.w900, letterSpacing: -1.9))),
      const SizedBox(height: 14),
      Glass(dark: true, padding: const EdgeInsets.all(8), child: GridView.count(
        crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 5, crossAxisSpacing: 5, mainAxisExtent: 48,
        children: [for (final key in ['1','2','3','4','5','6','7','8','9','clear','0','back'])
          Material(color: Colors.white.withValues(alpha: .08), borderRadius: BorderRadius.circular(12),
            child: InkWell(borderRadius: BorderRadius.circular(12), onTap: () => keyTap(key),
              child: Semantics(button: true, label: key == 'back' ? 'Delete digit' : key == 'clear' ? 'Clear amount' : key,
                child: Center(child: key == 'back' ? const Icon(Icons.backspace_outlined, color: Colors.white, size: 21)
                    : Text(key == 'clear' ? 'AC' : key, style: TextStyle(color: Colors.white,
                      fontSize: key == 'clear' ? 13 : 24, fontWeight: FontWeight.w700))))))]),
      ),
    ]),
  );

  Widget methodsCard() => Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text('How will they pay?', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 4),
    const Text('Select a payment method. No SurePesa account required for external collections in the planned live integration.',
      style: TextStyle(fontSize: 12, color: muted, height: 1.35)),
    const SizedBox(height: 12),
    if (amount == 0) const Padding(padding: EdgeInsets.only(bottom: 9),
      child: Text('Enter an amount to collect, or select Pay bills.', style: TextStyle(color: amber, fontSize: 12))),
    GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 8, mainAxisSpacing: 8, mainAxisExtent: 88,
      children: [
        methodTile(Icons.smartphone_rounded, 'Mobile money', 'USSD push demo', const Color(0xFFE1F3E7), () => openMethod(Rail.mobileMoney), amount > 0),
        methodTile(Icons.qr_code_2_rounded, 'Scan to pay', 'Demo QR', const Color(0xFFE4F1ED), () => openMethod(Rail.qr), amount > 0),
        methodTile(Icons.credit_card_rounded, 'Card', 'SDK placeholder', const Color(0xFFE5ECF5), () => openMethod(Rail.card), amount > 0),
        methodTile(Icons.account_balance_rounded, 'Bank payment', 'Integration demo', const Color(0xFFE5ECF5), () => openMethod(Rail.bank), amount > 0),
        methodTile(Icons.bolt_rounded, 'Live PushBill', 'Remote payer demo', const Color(0xFFEDE8FA), () => openMethod(Rail.pushBill), amount > 0),
        methodTile(Icons.receipt_long_rounded, 'Pay bills', 'GePG · school fees', const Color(0xFFF5EDDD), openBills, true),
      ]),
  ]));

  Widget methodTile(IconData icon, String title, String subtitle, Color color, VoidCallback action, bool enabled) =>
    Material(color: color.withValues(alpha: enabled ? 1 : .55), borderRadius: BorderRadius.circular(17),
      child: InkWell(borderRadius: BorderRadius.circular(17), onTap: enabled ? action : null,
        child: Padding(padding: const EdgeInsets.all(9), child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: enabled ? green : muted, size: 24), const SizedBox(height: 5),
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: enabled ? ink : muted, fontWeight: FontWeight.w800)),
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: muted)),
          ]))));

  Widget activity() => frame('activity', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Terminal activity', style: Theme.of(context).textTheme.headlineSmall),
    const Text('This demo session · Latest first', style: TextStyle(color: muted)),
    const SizedBox(height: 12),
    if (engine.sales.isEmpty) const Glass(child: Padding(padding: EdgeInsets.all(18), child: Text('No transactions yet. Start your first demo payment.'))),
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
    const Text('Demo session · Not a settlement statement', style: TextStyle(color: muted)),
    const SizedBox(height: 12),
    Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Merchant collections (simulated)', style: TextStyle(color: muted)),
      Text(tzs(engine.merchantTotal), style: Theme.of(context).textTheme.headlineLarge),
      const Divider(),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Paid bills · separate destination'), trailing: Text(tzs(engine.billTotal), style: const TextStyle(fontWeight: FontWeight.w800))),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Confirmed demo payments'), trailing: Text('${engine.paidCount}')),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Pending payments'), trailing: Text('${engine.pending}')),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Declined'), trailing: Text('${engine.sales.where((s) => s.status == SaleStatus.declined).length}')),
    ])),
    const SizedBox(height: 12),
    const Text('Pending attempts are not counted as collected funds. Data resets when the app is restarted.', style: TextStyle(color: muted, height: 1.4)),
  ]));

  Widget settings() => frame('settings', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Terminal settings', style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 12),
    Glass(child: Column(children: [
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.storefront_rounded), title: Text('Demo Store'), subtitle: Text('Mikocheni · Till 01')),
      const Divider(),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tactile feedback'), value: engine.haptics, onChanged: engine.setHaptics),
      const Divider(),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.print_outlined), title: Text('Receipt printer'), subtitle: Text('Not connected · manufacturer SDK required')),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.credit_card_outlined), title: Text('Card reader'), subtitle: Text('Not connected · certified acquiring SDK required')),
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.cloud_off_outlined), title: Text('Shared API'), subtitle: Text('Not connected · isolated local simulation')),
    ])),
    const SizedBox(height: 12),
    OutlinedButton.icon(onPressed: () { setState(() { digits = ''; tab = 0; }); engine.lock(); },
      icon: const Icon(Icons.lock_outline), label: const Text('Lock demo terminal')),
    const SizedBox(height: 10),
    const Text('SurePesa POS 0.1 · Sandbox only', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
  ]));
}

IconData railIcon(Rail rail) => switch (rail) {
  Rail.mobileMoney => Icons.smartphone_rounded,
  Rail.qr => Icons.qr_code_2_rounded,
  Rail.card => Icons.credit_card_rounded,
  Rail.bank => Icons.account_balance_rounded,
  Rail.pushBill => Icons.bolt_rounded,
};

class MethodDetails {
  const MethodDetails({this.network, this.phone});
  final String? network;
  final String? phone;
}
class MethodSheet extends StatefulWidget {
  const MethodSheet({super.key, required this.rail, required this.amount, this.bill});
  final Rail rail;
  final int amount;
  final String? bill;
  @override
  State<MethodSheet> createState() => _MethodSheetState();
}
class _MethodSheetState extends State<MethodSheet> {
  String network = demoNetworks.first;
  final phone = TextEditingController(text: '0700000001');
  bool get phoneNeeded => widget.rail == Rail.mobileMoney || widget.rail == Rail.pushBill;
  @override
  void dispose() { phone.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SafeArea(child: Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Icon(railIcon(widget.rail), color: green), const SizedBox(width: 8),
          Expanded(child: Text(railName(widget.rail), style: Theme.of(context).textTheme.headlineSmall)), const SandboxTag()]),
        const SizedBox(height: 10),
        Text(tzs(widget.amount), style: Theme.of(context).textTheme.headlineLarge),
        Text(widget.bill ?? 'Demo Store · Till 01', style: const TextStyle(color: muted)),
        const SizedBox(height: 14),
        if (widget.rail == Rail.mobileMoney) ...[
          const Text('Select mobile network', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 7, runSpacing: 7, children: [
            for (final n in demoNetworks)
              ChoiceChip(label: Text(n), selected: network == n, onSelected: (_) => setState(() => network = n)),
          ]), const SizedBox(height: 14),
        ],
        if (phoneNeeded) ...[
          TextField(controller: phone, keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Test phone number', helperText: '0700000001–0700000009 only',
              prefixIcon: Icon(Icons.phone_outlined), border: OutlineInputBorder())),
          const SizedBox(height: 10),
          const Text('In a live integration the customer authorizes on their own phone. No PIN is entered on this terminal.', style: TextStyle(color: muted, height: 1.45)),
        ] else if (widget.rail == Rail.qr)
          const Text('A non-payable demonstration QR will be generated. Real TANQR requires an authorized acquiring integration.', style: TextStyle(color: muted, height: 1.45))
        else if (widget.rail == Rail.card)
          const Text('Card reader not connected. This is a simulated hardware event only. Never enter card numbers or bank PINs here.', style: TextStyle(color: muted, height: 1.45))
        else
          const Text('Bank integration placeholder. No account details or credentials are collected.', style: TextStyle(color: muted, height: 1.45)),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: !phoneNeeded || RegExp(r'^070000000[1-9]$').hasMatch(phone.text)
            ? () => Navigator.pop(context, MethodDetails(network: network, phone: phoneNeeded ? phone.text : null)) : null,
          icon: Icon(railIcon(widget.rail)), label: Text(widget.rail == Rail.qr ? 'Generate demo QR' : 'Start simulated payment')),
      ]))));
}

class SaleScreen extends StatelessWidget {
  const SaleScreen({super.key, required this.engine, required this.id});
  final PosEngine engine;
  final String id;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: engine, builder: (context, _) {
    final sale = engine.find(id);
    if (sale == null) return const Scaffold(body: Center(child: Text('Demo transaction not found')));
    final paid = sale.status == SaleStatus.paid;
    final pending = sale.status == SaleStatus.pending;
    final statusColor = pending ? amber : paid ? green : const Color(0xFFB33A32);
    return Scaffold(
      appBar: AppBar(title: const Brand(), actions: const [SandboxTag(), SizedBox(width: 12)]),
      body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(18), child: Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 450), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Glass(child: Column(children: [
            Container(width: 76, height: 76, decoration: BoxDecoration(color: statusColor.withValues(alpha: .10), shape: BoxShape.circle),
              child: Center(child: pending
                ? (MediaQuery.disableAnimationsOf(context) ? Icon(Icons.timelapse_rounded, color: statusColor, size: 36)
                  : SizedBox(width: 42, height: 42, child: CircularProgressIndicator(color: statusColor, strokeWidth: 3)))
                : Icon(paid ? Icons.check_circle_outline_rounded : Icons.cancel_outlined, size: 48, color: statusColor))),
            const SizedBox(height: 12),
            Text(pending ? 'Awaiting authorization' : paid ? 'Simulated payment successful' : 'Payment declined',
              textAlign: TextAlign.center, style: TextStyle(color: statusColor, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            Text(tzs(sale.amount), style: Theme.of(context).textTheme.headlineLarge, textAlign: TextAlign.center),
            Text(sale.channel, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
            const SizedBox(height: 12),
            if (pending && sale.rail == Rail.qr) ...[
              QrImageView(data: sale.demoQr, size: 176, backgroundColor: Colors.white),
              const Text('DEMO QR — NOT PAYABLE', style: TextStyle(color: amber, fontSize: 11, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
            ],
            Text(pending ? 'No actual provider request was sent. A pending payment is not a failure or a receipt.' : 'This result is from the local simulator. No real money moved.',
              textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.45)),
            const Divider(height: 28),
            Text(sale.destination, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(sale.id, style: const TextStyle(color: muted, fontSize: 12)),
          ])),
          const SizedBox(height: 14),
          if (pending) ...[
            Glass(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('SANDBOX CONTROLS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.2, color: muted)),
              const SizedBox(height: 7),
              const Text('Simulate the external provider outcome for this payment.'),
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
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demo receipt copied. Not proof of payment.')));
            }, icon: const Icon(Icons.receipt_long_rounded), label: const Text('Copy demo receipt')),
            if (paid) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Hardware printing unavailable in this pilot.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12))),
            FilledButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.add_rounded), label: const Text('Done')),
          ],
        ]))))));
  });
}
