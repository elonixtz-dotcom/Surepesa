import 'package:flutter/material.dart';
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart';

class GoalSettlementsScreen extends StatefulWidget {
  const GoalSettlementsScreen({super.key, required this.goalId});
  final String goalId;
  @override
  State<GoalSettlementsScreen> createState() => _GoalSettlementsScreenState();
}

class _GoalSettlementsScreenState extends State<GoalSettlementsScreen> {
  Map<String, dynamic>? _funding;
  List<Map<String, dynamic>> _agreements = [];
  Map<String, dynamic>? _recovery;
  String? _recoveryId;
  bool _busy = false;
  Object? _error;

  List<Map<String, dynamic>> _rows(Object? value) => (value as List? ?? []).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get _members => _rows(_funding?['members']);
  String get _currency => _funding?['currencyCode']?.toString() ?? 'TZS';
  String _money(Object? value) => formatMinorUnits(value?.toString(), _currency);
  BigInt? _minor(Object? value) => BigInt.tryParse(value?.toString() ?? '');
  String _name(Object? id) {
    if (id == AppScope.read(context).me?.id) return 'You';
    for (final m in _members) {
      if (m['userId'] == id) return m['name']?.toString() ?? 'Circle member';
    }
    return 'Former or unavailable member';
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _recovery = null;
      _recoveryId = null;
    });
    try {
      final api = AppScope.read(context).circles;
      final funding = await api.goalFunding(widget.goalId);
      final agreements = await api.goalSettlements(widget.goalId);
      final active = agreements.where((a) => a['status'] == 'AGREED').firstOrNull;
      Map<String, dynamic>? recovery;
      if (active != null) {
        try {
          recovery = await api.settlementRecovery(widget.goalId, active['id'] as String);
        } catch (_) {
          recovery = null;
        }
      }
      if (mounted) {
        setState(() {
          _funding = funding;
          _agreements = agreements;
          _recovery = recovery;
          _recoveryId = active?['id'] as String?;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _ready => !_busy && _error == null && _funding != null;
  bool get _disputed => _funding?['disputed'] != false;
  bool get _active => _agreements.any((a) => a['status'] == 'PROPOSED' || a['status'] == 'AGREED');
  bool get _eligiblePolicy => const {'JOINT_APPROVAL', 'MAJORITY_APPROVAL'}.contains(_funding?['releasePolicy']);

  Future<void> _run(Future<Object?> Function() action) async {
    if (!_ready) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _refresh();
  }

  Future<bool> _confirm(String title, String details, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(child: Text(details)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
                ],
              )) ==
      true;

  Future<void> _propose() async {
    if (!_ready || _disputed || _active || !_eligiblePolicy) return;
    final balance = _minor(_funding?['balanceMinor']);
    final members = List<Map<String, dynamic>>.from(_members);
    if (balance == null || balance <= BigInt.zero || members.length < 2) return;
    final amounts = <String, String>{for (final m in members) m['userId'] as String: '0'};
    String reason = '';
    final input = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
              BigInt? parse(String s) => RegExp(r'^[0-9]{1,16}$').hasMatch(s.trim()) ? BigInt.parse(s.trim()) * BigInt.from(100) : null;
              final values = amounts.values.map(parse).toList();
              final valid = values.every((v) => v != null);
              final total = values.fold(BigInt.zero, (BigInt sum, BigInt? v) => sum + (v ?? BigInt.zero));
              return AlertDialog(
                title: const Text('Propose full-balance settlement'),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Confirmed goal balance: ${_money(balance)}'),
                  const Text(
                      'Enter a whole-shilling allocation for every active member, including zero. Each recipient receives only their own allocation through the existing approval and PIN process.'),
                  for (final m in members)
                    TextFormField(
                        key: ValueKey(m['userId']),
                        initialValue: amounts[m['userId']],
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: '${_name(m['userId'])} ($_currency)'),
                        onChanged: (v) => update(() => amounts[m['userId'] as String] = v)),
                  TextField(
                      maxLength: 1000,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(labelText: 'Settlement reason'),
                      onChanged: (v) => update(() => reason = v)),
                  Text('Allocated: ${_money(total)}'),
                  Text('Unallocated: ${_money(balance - total)}'),
                  const Text('Submitting reserves the goal balance. It does not move money.'),
                ])),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  FilledButton(
                      onPressed: valid && total == balance && reason.trim().isNotEmpty
                          ? () => Navigator.pop(ctx, {
                                'reason': reason.trim(),
                                'allocations': amounts.entries
                                    .map((e) => <String, String>{'userId': e.key, 'amount': parse(e.value)!.toString()})
                                    .toList()
                              })
                          : null,
                      child: const Text('Review')),
                ],
              );
            }));
    if (!mounted || input == null) return;
    final allocations = input['allocations'] as List<Map<String, String>>;
    final review = allocations.map((a) => '${_name(a['userId'])}: ${_money(a['amount'])}').join('\n');
    if (!await _confirm('Review allocations',
        "${input['reason']}\n\n$review\n\nEvery member must consent separately. No payment is authorized.", 'Submit proposal')) {
      return;
    }
    if (mounted) await _run(() => AppScope.read(context).circles.proposeSettlement(widget.goalId, input['reason'] as String, allocations));
  }

  Future<void> _decide(Map<String, dynamic> a, bool accept) async {
    final details = _rows(a['allocations']).map((r) => '${_name(r['userId'])}: ${_money(r['amountMinor'])}').join('\n');
    if (!await _confirm(
        accept ? 'Accept these allocations?' : 'Reject settlement?',
        "${a['reason']}\n\n$details\n\n${accept ? 'Your consent is recorded. Payment requires separate withdrawal approval and PIN.' : 'This cancels the proposal without moving funds.'}",
        accept ? 'Accept terms' : 'Reject proposal')) {
      return;
    }
    if (mounted) await _run(() => AppScope.read(context).circles.decideSettlement(widget.goalId, a['id'] as String, accept: accept));
  }

  Future<void> _cancel(Map<String, dynamic> a) async {
    if (!await _confirm(
        'Stop agreed settlement?',
        'Cancellation is allowed only before any payout and after the server verifies there are no unresolved payments.',
        'Stop settlement')) {
      return;
    }
    if (mounted) await _run(() => AppScope.read(context).circles.cancelSettlement(widget.goalId, a['id'] as String));
  }

  Future<void> _request(Map<String, dynamic> a, Map<String, dynamic> own) async {
    if (_disputed || _recoveryId != a['id'] || _recovery?['canResume'] != true) return;
    if (!await _confirm(
        'Request your allocated funds',
        "${_money(own['amountMinor'])} to your personal wallet. This creates a withdrawal request, not a payment. Return to the goal withdrawals section for approval and PIN authorization.",
        'Request withdrawal')) {
      return;
    }
    if (mounted) await _run(() => AppScope.read(context).circles.requestSettlementWithdrawal(widget.goalId, a['id'] as String));
  }

  Future<void> _escalate(Map<String, dynamic> a) async {
    if (!_ready || a['status'] != 'AGREED') return;
    String reason = '';
    final note = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: const Text('Request reconciliation review'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text(
                        'Record the issue for authorized support review. Do not include PINs, passwords or other credentials. This does not authorize a payment.'),
                    TextField(
                        maxLength: 1000,
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(labelText: 'Describe the issue'),
                        onChanged: (v) => update(() => reason = v)),
                  ])),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                    FilledButton(
                        onPressed: reason.trim().isEmpty ? null : () => Navigator.pop(ctx, reason.trim()),
                        child: const Text('Record request')),
                  ],
                )));
    if (!mounted || note == null) return;
    await _run(() => AppScope.read(context).circles.requestSettlementEscalation(widget.goalId, a['id'] as String, note));
  }

  Widget _card(Map<String, dynamic> a) {
    final status = a['status'];
    final rows = _rows(a['allocations']);
    final me = AppScope.read(context).me?.id;
    final own = rows.where((r) => r['userId'] == me).firstOrNull;
    final consented = rows.where((r) => r['acceptedAt'] != null).length;
    final recovery = _recoveryId == a['id'] ? _recovery : null;
    final verifiedRows = _rows(recovery?['allocations']);
    final paid = verifiedRows.where((r) => r['state'] == 'PAID').length;
    final canResume = recovery?['canResume'] == true;
    final reviewRequired = recovery?['reviewRequired'] == true;
    final verified = recovery != null && !reviewRequired && recovery['paidMinor'] != null && recovery['outstandingMinor'] != null;
    String paymentState(Map<String, dynamic> r) {
      final verifiedRow = verifiedRows.where((v) => v['userId'] == r['userId']).firstOrNull;
      if (verifiedRow != null) return verifiedRow['state'].toString().replaceAll('_', ' ').toLowerCase();
      if (status == 'AGREED' && !verified) return 'Payment verification pending';
      return r['withdrawal']?['status']?.toString() ?? 'Not requested';
    }

    final w = own?['withdrawal'] as Map<String, dynamic>?;
    final escalation = _rows(a['escalations']).firstOrNull;
    return SpCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Settlement: $status', style: const TextStyle(fontWeight: FontWeight.bold)),
      Text('Proposed by ${_name(a['proposedById'])}'),
      Text('Original agreement balance: ${_money(a['balanceMinor'])}'),
      SelectableText(a['reason'].toString()),
      Text('$consented of ${rows.length} members accepted'),
      LinearProgressIndicator(value: rows.isEmpty ? 0.0 : consented / rows.length),
      for (final r in rows)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_name(r['userId'])),
            subtitle: Text("${r['acceptedAt'] != null ? 'Accepted' : 'Pending consent'} · ${paymentState(r)}"),
            trailing: Text(_money(r['amountMinor']))),
      if (status == 'PROPOSED' && own != null)
        Wrap(spacing: 8, children: [
          FilledButton(
              onPressed: _ready && !_disputed && own['acceptedAt'] == null ? () => _decide(a, true) : null,
              child: const Text('Accept terms')),
          OutlinedButton(onPressed: _ready ? () => _decide(a, false) : null, child: const Text('Reject proposal')),
        ]),
      if (status == 'AGREED' && own != null) ...[
        const InfoNotice(text: 'Agreed allocations are reserved. Existing withdrawal approvals and PIN authorization still apply.'),
        if (recovery == null)
          const InfoNotice(
              text:
                  'Recovery verification unavailable. Refresh or contact support for reconciliation. No new allocation request is permitted here.')
        else if (reviewRequired) ...[
          const InfoNotice(text: 'Financial reconciliation required. Remaining funds stay reserved; no new payout can be requested.'),
          Text(recovery['reviewReason']?.toString() ?? 'Settlement records require review.'),
          SelectableText('Settlement reference: ${a['id']}'),
        ] else if (verified) ...[
          Text('Verified payouts: ${_money(recovery['paidMinor'])}'),
          Text('Outstanding reserved funds: ${_money(recovery['outstandingMinor'])}'),
          if (!canResume) const InfoNotice(text: 'Settlement remains on hold. Resolve the dispute before resuming.'),
        ],
        if ((_minor(own['amountMinor']) ?? BigInt.zero) > BigInt.zero &&
            (w == null || const {'REJECTED', 'CANCELLED'}.contains(w['status'])))
          FilledButton(
              onPressed: _ready && !_disputed && canResume ? () => _request(a, own) : null, child: const Text('Request my allocation')),
        if (w != null && const {'PENDING_APPROVAL', 'APPROVED'}.contains(w['status']))
          OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Review goal withdrawals')),
        if (verified && paid == 0)
          TextButton(onPressed: _ready ? () => _cancel(a) : null, child: const Text('Stop settlement before payment')),
        if (paid > 0)
          InfoNotice(
              text:
                  '$paid allocation payment(s) recorded. Remaining funds stay reserved. Review pending allocations or register a dispute if reconciliation is needed.'),
      ],
      if (escalation != null) ...[
        const InfoNotice(text: 'Reconciliation request recorded. This is not confirmation that a support officer has reviewed it.'),
        SelectableText('Review reference: ${escalation['id']}'),
      ] else if (status == 'AGREED' && own != null)
        OutlinedButton(onPressed: _ready ? () => _escalate(a) : null, child: const Text('Request reconciliation review')),
      if (status == 'COMPLETED') const InfoNotice(text: 'Settlement completed. All required payments confirmed.'),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final canPropose = _ready &&
        !_disputed &&
        !_active &&
        _eligiblePolicy &&
        _members.length >= 2 &&
        _members.every((m) => m['acceptedPolicy'] == true) &&
        (_minor(_funding?['balanceMinor']) ?? BigInt.zero) > BigInt.zero;
    return Scaffold(
      appBar: AppBar(title: const Text('Collective settlement')),
      body: SafeArea(
          child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
          const InfoNotice(
              text:
                  'Simulated funds only. Settlement allocates the entire goal balance by unanimous consent, not by organizer discretion.'),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            const InfoNotice(text: 'Unable to verify current settlement details. Refresh before acting.'),
            TextButton(onPressed: _busy ? null : _refresh, child: const Text('Refresh')),
          ],
          if (_funding != null) ...[
            Text('Goal balance: ${_money(_funding!['balanceMinor'])}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            if (_disputed) const InfoNotice(text: 'Goal dispute hold active or unverified. Settlement payments are paused.'),
            if (!_eligiblePolicy)
              const InfoNotice(text: 'Use the existing individual allocation or merchant-only withdrawal rules for this goal.'),
            if (!_active && _eligiblePolicy) FilledButton(onPressed: canPropose ? _propose : null, child: const Text('Propose settlement')),
            if (_agreements.isEmpty) const Text('No collective settlement agreements.'),
            for (final a in _agreements) ...[_card(a), const SizedBox(height: 12)],
          ],
        ]),
      )),
    );
  }
}
