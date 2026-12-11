import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/solara.dart';
import 'preview.dart';

String _money(int value) => 'TZS ${NumberFormat.decimalPattern('en_US').format(value)}';

class OperationsWorkspace extends StatefulWidget {
  const OperationsWorkspace({super.key, this.initialWakala = true});
  final bool initialWakala;
  @override
  State<OperationsWorkspace> createState() => _OperationsWorkspaceState();
}

class _OperationsWorkspaceState extends State<OperationsWorkspace> {
  final OperationsPreview data = OperationsPreview();
  late bool wakala = widget.initialWakala;
  int tab = 0;
  static const colors = <String, Color>{
    'M-Pesa': Color(0xFFC92439), 'Mixx by Yas': Color(0xFF245DBD),
    'Airtel Money': Color(0xFFE22E35), 'HaloPesa': Color(0xFFB27A00),
    'CRDB': Color(0xFF14784A), 'NBC': Color(0xFF2356A4),
  };
  static const icons = <Service, IconData>{
    Service.cashIn: Icons.south_west_rounded, Service.cashOut: Icons.north_east_rounded,
    Service.send: Icons.send_rounded, Service.electricity: Icons.bolt_rounded,
    Service.school: Icons.school_rounded, Service.bill: Icons.receipt_long_rounded,
    Service.airtime: Icons.phone_android_rounded, Service.refill: Icons.account_balance_wallet_rounded,
    Service.collection: Icons.payments_rounded, Service.pushBill: Icons.notifications_active_rounded,
    Service.link: Icons.link_rounded,
  };
  List<Service> get services => wakala
      ? const [Service.cashIn, Service.cashOut, Service.send, Service.electricity, Service.school, Service.bill, Service.airtime, Service.refill]
      : const [Service.collection, Service.link, Service.pushBill];

  void _mutate(VoidCallback work) {
    try {
      setState(work);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _open(Service service, {String? preferred}) async {
    if (data.unresolved || data.connected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Resolve pending activity or connect a sample account first.')));
      return;
    }
    final request = await Navigator.of(context).push<_Draft>(MaterialPageRoute(
      builder: (_) => _OperationForm(service: service, data: data, preferred: preferred),
    ));
    if (!mounted || request == null) return;
    try {
      setState(() {
        data.start(service, request.provider, request.amount, request.reference);
        tab = 1;
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return GradientBackground(child: Scaffold(
      appBar: AppBar(title: const SurePesaLogo(onDark: true, size: 24),
        actions: [IconButton(tooltip: 'Activity inbox', onPressed: () => setState(() => tab = 1), icon: const Icon(Icons.notifications_none_rounded))]),
      body: SafeArea(top: false, child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 650),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
          const Text('SANDBOX PREVIEW · Sample data only. No real payments or account connections.',
            style: TextStyle(color: SpColors.warning, fontWeight: FontWeight.w600, fontSize: 12)),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Business'), icon: Icon(Icons.storefront_rounded)),
              ButtonSegment(value: true, label: Text('Wakala'), icon: Icon(Icons.point_of_sale_rounded))],
            selected: {wakala}, onSelectionChanged: (v) => setState(() { wakala = v.first; tab = 0; })),
          const SizedBox(height: 16),
          if (tab == 0) ..._home(),
          if (tab == 1) ..._activity(),
          if (tab == 2) ..._connections(),
          if (tab == 3) ..._assistant(),
        ]),
      ))),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Activity'),
          NavigationDestination(icon: Icon(Icons.hub_outlined), label: 'Connect'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), label: 'Assistant'),
        ]),
    ));
  }

  Widget _heading(String text) => Padding(padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)));

  List<Widget> _home() => [
    SolaraHero(padding: const EdgeInsets.all(12), child: Container(padding: const EdgeInsets.all(22), decoration: BoxDecoration(
      gradient: SpColors.brandGradient, borderRadius: BorderRadius.circular(SpRadii.hero)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(wakala ? 'Connected electronic float' : 'Sample payments collected', style: const TextStyle(color: Colors.white)),
        const SizedBox(height: 8),
        Text(_money(wakala ? data.totalFloat : data.collected), style: moneyStyle(size: 31, color: Colors.white)),
        const SizedBox(height: 16),
        Text(wakala ? 'Recorded physical cash  ·  ${_money(data.cash)}' : 'Provider-backed collections · No personal wallet',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      ]))),
    _heading(wakala ? 'Agency services' : 'Accept payments'),
    GridView.count(crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.12, crossAxisSpacing: 9, mainAxisSpacing: 9,
      children: services.map((s) => SpCard(padding: const EdgeInsets.all(8), onTap: () => _open(s),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icons[s], color: SpColors.teal, size: 26), const SizedBox(height: 8),
          Text(s.label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ]))).toList()),
    _heading('Connected providers'),
    ...data.connected.map((p) => Padding(padding: const EdgeInsets.only(bottom: 8),
      child: SpCard(padding: const EdgeInsets.all(4), child: ListTile(
        leading: CircleAvatar(backgroundColor: colors[p], child: Text(p[0], style: const TextStyle(color: Colors.white))),
        title: Text(p),
        subtitle: Text(wakala ? (data.float[p]! < 100000 ? 'Low sample float' : 'Sample agency account') : 'Sample collection channel'),
        trailing: wakala ? Text(_money(data.float[p]!), style: moneyStyle(size: 13)) : const Icon(Icons.check_circle_outline),
      )))),
    _heading('Latest activity'),
    if (data.entries.where((e) => e.service.business != wakala).isEmpty)
      const SpCard(child: Text('No sample activity yet. Start a service above.'))
    else ...data.entries.where((e) => e.service.business != wakala).take(3).map(_entryCard),
  ];

  List<Widget> _activity() => [
    _heading('Transaction inbox'),
    const Text('Simulate a provider response here. A pending withdrawal never permits cash handover.'),
    const SizedBox(height: 12),
    if (data.entries.isEmpty) const SpCard(child: Text('No activity yet. Create a sample request from Home.')),
    ...data.entries.map(_entryCard),
  ];

  Widget _entryCard(PreviewEntry e) {
    final status = switch(e.status) {
      PreviewStatus.pending => 'Awaiting sample provider',
      PreviewStatus.confirmed => 'Sample confirmed · cash not handed over',
      PreviewStatus.completed => 'Sample completed',
      PreviewStatus.failed => 'Sample failed',
    };
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: SpCard(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(e.service.label, style: const TextStyle(fontWeight: FontWeight.w800))),
          Text(_money(e.amount), style: moneyStyle()),
        ]),
        const SizedBox(height: 5), Text('${e.provider} · ${e.id} · ${e.reference}'),
        const SizedBox(height: 6), Text(status, style: TextStyle(color:
          e.status == PreviewStatus.failed ? SpColors.negative :
          e.status == PreviewStatus.pending ? SpColors.warning : SpColors.positive)),
        if (e.status == PreviewStatus.pending) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _mutate(() => data.resolve(e, true)), child: const Text('Simulate confirmation')),
          TextButton(onPressed: () => _mutate(() => data.resolve(e, false)), child: const Text('Simulate failure')),
        ],
        if (e.status == PreviewStatus.confirmed) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: () => _mutate(() => data.recordCash(e)), child: const Text('Record sample cash handover')),
        ],
      ])));
  }

  List<Widget> _connections() => [
    _heading('Connect financial services'),
    const Text('These are local sample accounts, not live provider integrations. No SIM PINs or bank credentials are requested.'),
    const SizedBox(height: 12),
    ...OperationsPreview.providers.map((p) => Padding(padding: const EdgeInsets.only(bottom: 8),
      child: SpCard(padding: const EdgeInsets.all(4), child: SwitchListTile(
        secondary: CircleAvatar(backgroundColor: colors[p], child: Text(p[0], style: const TextStyle(color: Colors.white))),
        title: Text(p), subtitle: Text(data.connected.contains(p) ? 'Sample connected' : 'Not connected'),
        value: data.connected.contains(p), onChanged: data.unresolved ? null : (v) => _mutate(() => data.setConnected(p, v)),
      )))),
  ];

  List<Widget> _assistant() {
    final low = data.connected.where((p) => data.float[p]! < 100000).toList();
    return [
      _heading('SUREPESA Assistant'),
      const Text('Rule-based sandbox assistance. Live monitoring, AI and supplier APIs are not connected.'),
      const SizedBox(height: 12),
      SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Liquidity check', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text('Physical cash: ${_money(data.cash)}'),
        Text('Sample replenishment reserve: ${_money(data.refillReserve)}'),
        if (low.isEmpty) const Text('No connected provider below the sample threshold of TZS 100,000.'),
        for (final p in low) ...[
          const SizedBox(height: 12),
          Text('$p float: ${_money(data.float[p]!)}', style: const TextStyle(color: SpColors.warning, fontWeight: FontWeight.w700)),
          FilledButton(onPressed: () => _open(Service.refill, preferred: p), child: Text('Preview $p replenishment')),
        ],
      ])),
      const SizedBox(height: 12),
      SpCard(child: Text(data.unresolved ? 'An operation needs a provider response or handover.' : 'No unresolved sample transactions.')),
    ];
  }
}

class _Draft {
  const _Draft(this.provider, this.amount, this.reference);
  final String provider;
  final int amount;
  final String reference;
}

class _OperationForm extends StatefulWidget {
  const _OperationForm({required this.service, required this.data, this.preferred});
  final Service service;
  final OperationsPreview data;
  final String? preferred;
  @override
  State<_OperationForm> createState() => _OperationFormState();
}

class _OperationFormState extends State<_OperationForm> {
  final form = GlobalKey<FormState>();
  final amount = TextEditingController(text: '50000');
  final reference = TextEditingController(text: 'SAMPLE-001');
  late String provider = widget.data.connected.contains(widget.preferred) ? widget.preferred! : widget.data.connected.first;
  @override
  void dispose() { amount.dispose(); reference.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.service.label)),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
      child: Form(key: form, child: ListView(padding: const EdgeInsets.all(18), children: [
        const Text('Preview only. Use the example reference, not a real customer number or PIN.'),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(initialValue: provider, decoration: const InputDecoration(labelText: 'Provider'),
          items: widget.data.connected.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
          onChanged: (v) { if (v != null) setState(() => provider = v); }),
        const SizedBox(height: 12),
        TextFormField(controller: amount, decoration: const InputDecoration(labelText: 'Amount (TZS)'),
          keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          validator: (s) { final a = int.tryParse(s ?? ''); return a == null || a < 100 || a > 10000000 ? 'Enter TZS 100 to 10,000,000' : null; }),
        const SizedBox(height: 12),
        TextFormField(controller: reference, maxLength: 40, decoration: const InputDecoration(labelText: 'Sample reference'),
          validator: (s) => (s ?? '').trim().isEmpty ? 'Enter a sample reference' : null),
        if (!widget.service.business) Text('Sample provider float: ${_money(widget.data.float[provider]!)}'),
        if (widget.service == Service.cashOut) Text('Physical cash: ${_money(widget.data.cash)}'),
        if (widget.service == Service.refill) Text('Sample funding reserve: ${_money(widget.data.refillReserve)}'),
        const SizedBox(height: 16),
        FilledButton(onPressed: () {
          if (form.currentState!.validate()) Navigator.pop(context, _Draft(provider, int.parse(amount.text), reference.text));
        }, child: const Text('Create sample request')),
      ])),
    ))),
  );
}
