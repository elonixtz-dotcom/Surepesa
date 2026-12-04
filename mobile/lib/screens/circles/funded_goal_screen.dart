import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart';
import '../pay/pin_sheet.dart';

class FundedGoalScreen extends StatefulWidget {
  const FundedGoalScreen({super.key, required this.goalId});
  final String goalId;

  @override
  State<FundedGoalScreen> createState() => _FundedGoalScreenState();
}

class _FundedGoalScreenState extends State<FundedGoalScreen> {
  Map<String, dynamic>? _funding;
  bool _busy = false;
  bool _loading = false;
  Object? _error;
  String? _pendingKey;
  String? _pendingAmount;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted || _loading) return;
    setState(() => _loading = true);
    try {
      final data = await AppScope.read(context).circles.goalFunding(widget.goalId);
      if (mounted) setState(() { _funding = data; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _members =>
      (_funding?['members'] as List? ?? []).cast<Map<String, dynamic>>();

  String get _currency => _funding?['currencyCode'] as String? ?? 'TZS';

  String _money(Object? value) => formatMinorUnits(value?.toString(), _currency);

  String get _rules => switch (_funding?['releasePolicy']) {
    'INDIVIDUAL_ALLOCATION' => 'Only your own confirmed allocation can be released to your wallet.',
    'JOINT_APPROVAL' => 'All designated approvers other than the requester must approve.',
    'MAJORITY_APPROVAL' => 'A strict majority of active members must agree, including the requester.',
    'DIRECT_PAYMENT' => 'Funds can only be paid to a merchant, with required majority approval.',
    _ => 'Unknown rules. Refresh before accepting or contributing.',
  };

  bool get _knownPolicy => const {'INDIVIDUAL_ALLOCATION', 'JOINT_APPROVAL', 'MAJORITY_APPROVAL', 'DIRECT_PAYMENT'}.contains(_funding?['releasePolicy']);

  Future<void> _accept() async {
    if (_busy || !_knownPolicy || _error != null) return;
    setState(() => _busy = true);
    try {
      final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Accept withdrawal rules'),
        content: Text('$_rules\n\nPolicy version: ${_funding!['policyVersion']}\nAll payments are simulated.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept')),
        ],
      ));
      if (!mounted || yes != true) return;
      await AppScope.read(context).circles.acceptGoalPolicy(widget.goalId);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contribute() async {
    if (_busy || _loading || _error != null) return;
    setState(() => _busy = true);
    try {
      final app = AppScope.read(context);
      var amount = _pendingAmount;
      if (amount == null) {
        final controller = TextEditingController();
        final raw = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Contribute from your wallet'),
          content: TextField(controller: controller, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'Amount ($_currency)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Review')),
          ],
        ));
        controller.dispose();
        if (!mounted || raw == null) return;
        amount = toMinorUnitsString(raw);
        if (amount == null || amount.length > 18 || BigInt.parse(amount) % BigInt.from(100) != BigInt.zero) {
          showError(context, 'Enter a positive whole shilling amount.');
          return;
        }
      }
      final contributionAmount = amount;
      final key = _pendingKey ?? newIdempotencyKey();
      final result = await showPinSheet<Map<String, dynamic>>(context,
        summary: 'Contribute ${_money(contributionAmount)} to ${_funding!['title']} using simulated wallet funds.',
        submit: (pin) {
          _pendingKey = key;
          _pendingAmount = contributionAmount;
          return app.circles.fundGoal(widget.goalId,
            amountMinor: contributionAmount, pin: pin, idempotencyKey: key);
        });
      if (!mounted) return;
      if (result?['status'] == 'SUCCESS') {
        _pendingAmount = null;
        _pendingKey = null;
        await app.paymentMade();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Contribution confirmed')));
      } else if (_pendingKey != null) {
        showError(context, 'Payment not confirmed. Resume the same attempt rather than create another payment.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) { await _load(); if (mounted) setState(() => _busy = false); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _funding;
    final userId = AppScope.read(context).me?.id;
    final accepted = userId != null && _members.any((m) => m['userId'] == userId && m['acceptedPolicy'] == true);
    final target = BigInt.tryParse(f?['targetAmountMinor']?.toString() ?? '') ?? BigInt.zero;
    final balance = BigInt.tryParse(f?['balanceMinor']?.toString() ?? '') ?? BigInt.zero;
    final ratio = target > BigInt.zero ? (balance.toDouble() / target.toDouble()).clamp(0.0, 1.0).toDouble() : 0.0;
    final ready = !_busy && !_loading && _error == null && _knownPolicy;
    return Scaffold(
      appBar: AppBar(title: Text(f?['title']?.toString() ?? 'Funded goal')),
      body: SafeArea(child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
          const InfoNotice(text: 'Simulated funds only. The goal balance is separate from personal wallets and contribution records.'),
          if (_error != null) ...[
            const InfoNotice(text: 'Unable to verify the latest goal balance. Refresh before taking action.'),
            TextButton(onPressed: _loading ? null : _load, child: const Text('Refresh')),
          ],
          if (_loading) const LinearProgressIndicator(),
          if (f != null) ...[
            const SizedBox(height: 12),
            SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_error == null ? 'Goal wallet balance' : 'Last retrieved goal wallet balance'),
              Text(_money(f['balanceMinor']), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: ratio),
              Text('Target: ${_money(f['targetAmountMinor'])}'),
              Text('Confirmed contribution records: ${_money(f['confirmedContributionsMinor'])}'),
              const Text('Wallet balance may be lower after withdrawals.'),
            ])),
            const SizedBox(height: 16),
            const Text('Withdrawal rules', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(_rules),
            if (!accepted && _knownPolicy)
              FilledButton(onPressed: ready ? _accept : null, child: const Text('Review and accept rules'))
            else if (accepted && (f['status'] == 'ACTIVE' || _pendingKey != null))
              FilledButton(onPressed: ready ? _contribute : null, child: Text(_pendingKey == null ? 'Contribute' : 'Resume contribution')),
            if (_pendingKey != null) const InfoNotice(text: 'An earlier payment attempt is unresolved. Resume the same attempt; do not start another.'),
            const SizedBox(height: 16),
            const Text('Member commitments', style: TextStyle(fontWeight: FontWeight.bold)),
            for (final m in _members)
              ListTile(contentPadding: EdgeInsets.zero,
                title: Text(m['name']?.toString() ?? 'Circle member'),
                subtitle: Text("${m['acceptedPolicy'] == true ? 'Rules accepted' : 'Acceptance pending'}\nDue: ${_money(m['dueMinor'])} · Missed: ${_money(m['missedMinor'])}"),
                trailing: Text(_money(m['paidMinor']))),
          ],
        ]),
      )),
    );
  }
}
