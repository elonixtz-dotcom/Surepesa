import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/funds.dart';
import '../../widgets/common.dart';
import '../pay/pin_sheet.dart';
import 'goal_disputes_screen.dart';
import 'goal_settlements_screen.dart';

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
      if (mounted) {
        setState(() {
          _funding = data;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _members => (_funding?['members'] as List? ?? []).cast<Map<String, dynamic>>();

  String get _currency => _funding?['currencyCode'] as String? ?? 'TZS';

  String _money(Object? value) => formatMinorUnits(value?.toString(), _currency);

  String get _rules => switch (_funding?['releasePolicy']) {
        'INDIVIDUAL_ALLOCATION' => 'Only your own confirmed allocation can be released to your wallet.',
        'JOINT_APPROVAL' => 'All designated approvers other than the requester must approve.',
        'MAJORITY_APPROVAL' => 'A strict majority of active members must agree, including the requester.',
        'DIRECT_PAYMENT' => 'Funds can only be paid to a merchant, with required majority approval.',
        _ => 'Unknown rules. Refresh before accepting or contributing.',
      };

  // Fail closed if the server has not supplied the hold status.
  bool get _financialHold => _funding?['disputed'] != false;
  bool get _settlementReserved => _funding?['settlementReserved'] != false;
  bool get _ordinaryHold => _financialHold || _settlementReserved;

  bool _releaseAllowed(Map<String, dynamic> w) {
    if (_financialHold) return false;
    if (!_settlementReserved) return w['settlementAgreementId'] == null;
    final a = _funding?['activeSettlement'];
    return a is Map && a['status'] == 'AGREED' && w['settlementAgreementId'] != null && w['settlementAgreementId'] == a['id'];
  }

  Future<void> _openSettlements() async {
    if (_busy || _loading) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GoalSettlementsScreen(goalId: widget.goalId),
    ));
    if (mounted) await _load();
  }

  Future<void> _openDisputes() async {
    if (_busy || _loading) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GoalDisputesScreen(goalId: widget.goalId),
    ));
    if (mounted) await _load();
  }

  bool get _knownPolicy =>
      const {'INDIVIDUAL_ALLOCATION', 'JOINT_APPROVAL', 'MAJORITY_APPROVAL', 'DIRECT_PAYMENT'}.contains(_funding?['releasePolicy']);

  String get _planLabel => switch (_funding?['contributionModel']) {
        'CUSTOM' => 'Customized monthly commitments',
        'GROUP_LUMP_SUM' => 'Group lump sum',
        _ => 'Equal contributions',
      };

  String _commitmentDescription(Map<String, dynamic> member) {
    final amount = member['commitmentMinor'];
    if (amount == null) return 'No fixed individual commitment';
    final cadence = _funding?['frequency'] == 'WEEKLY'
        ? 'weekly'
        : _funding?['frequency'] == 'MONTHLY'
            ? 'monthly'
            : 'one-time';
    return '${_money(amount)} $cadence';
  }

  Future<void> _accept() async {
    if (_busy || _loading || !_knownPolicy || _error != null) return;
    final me = AppScope.read(context).me?.id;
    final own = _members.where((m) => m['userId'] == me).toList();
    if (me == null || own.length != 1) return;
    final plan = _funding!;
    final reviewedVersion = plan['policyVersion'];
    if (reviewedVersion is! int || reviewedVersion <= 0) return;
    final commitment = _commitmentDescription(own.single);
    setState(() => _busy = true);
    try {
      final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('Review and accept goal plan'),
                content: SingleChildScrollView(
                    child: Text(
                  '${plan['title']}\nTarget: ${_money(plan['targetAmountMinor'])}\n'
                  '$_planLabel\nYour commitment: $commitment\n'
                  'Target date: ${plan['dueDate']?.toString().split('T').first ?? 'Not specified'}\n'
                  '${plan['planPeriods'] == null ? '' : "Contribution periods: ${plan['planPeriods']}\n"}'
                  '\nMember plan:\n${_members.map((m) => "${m['name'] ?? 'Circle member'}: ${_commitmentDescription(m)}").join('\n')}\n'
                  '\nWithdrawal rules:\n$_rules\n\nPolicy version: ${plan['policyVersion']}\n'
                  'Acceptance does not debit your wallet. Every contribution needs separate authorization. All funds are simulated.',
                )),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept')),
                ],
              ));
      if (!mounted || yes != true) return;
      await AppScope.read(context).circles.acceptGoalPolicy(widget.goalId, policyVersion: reviewedVersion);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contribute() async {
    if (_busy || _loading || _error != null || (_ordinaryHold && _pendingKey == null)) return;
    setState(() => _busy = true);
    try {
      final app = AppScope.read(context);
      var amount = _pendingAmount;
      if (amount == null) {
        final controller = TextEditingController();
        final raw = await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
                  title: const Text('Contribute from your wallet'),
                  content: TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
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
      final short = shortfallMessage(app.me?.walletIn(_currency), decimalOf(BigInt.parse(contributionAmount)));
      if (short != null) {
        showError(context, short);
        return;
      }
      final key = _pendingKey ?? newIdempotencyKey();
      final result = await showPinSheet<Map<String, dynamic>>(context,
          summary: 'Contribute ${_money(contributionAmount)} to ${_funding!['title']} using simulated wallet funds.', submit: (pin) {
        _pendingKey = key;
        _pendingAmount = contributionAmount;
        return app.circles.fundGoal(widget.goalId, amountMinor: contributionAmount, pin: pin, idempotencyKey: key);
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
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  List<Map<String, dynamic>> get _withdrawals => (_funding?['withdrawals'] as List? ?? []).cast<Map<String, dynamic>>();

  String _memberName(Object? id) {
    if (id == AppScope.read(context).me?.id) return 'You';
    for (final m in _members) {
      if (m['userId'] == id) return m['name']?.toString() ?? 'Circle member';
    }
    return 'Former or unavailable member';
  }

  String _destination(Map<String, dynamic> w) {
    if (w['destination'] == 'MEMBER_WALLET') {
      return w['requesterId'] == AppScope.read(context).me?.id
          ? 'Your personal wallet'
          : "${_memberName(w['requesterId'])}'s personal wallet";
    }
    final merchant = w['merchant'] as Map<String, dynamic>?;
    return merchant == null ? 'Merchant identity unavailable' : "${merchant['name']} · ${merchant['code'] ?? ''}";
  }

  Future<void> _requestRelease() async {
    if (_busy || _loading || _error != null || _ordinaryHold) return;
    final policy = _funding?['releasePolicy'];
    final amount = TextEditingController();
    final code = TextEditingController();
    final reason = TextEditingController();
    var destination = policy == 'DIRECT_PAYMENT' ? 'MERCHANT' : 'MEMBER_WALLET';
    setState(() => _busy = true);
    try {
      final input = await showDialog<Map<String, String>>(
          context: context,
          builder: (ctx) => StatefulBuilder(
              builder: (ctx, update) => AlertDialog(
                    title: const Text('Request a withdrawal'),
                    content: SingleChildScrollView(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('Goal: ${_funding!['title']}'),
                      Text('Wallet balance: ${_money(_funding!['balanceMinor'])}'),
                      const Text('Existing requests may reserve part of this balance.'),
                      TextField(
                          controller: amount,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: 'Amount ($_currency)')),
                      if (policy != 'DIRECT_PAYMENT' && policy != 'INDIVIDUAL_ALLOCATION')
                        DropdownButtonFormField<String>(
                            initialValue: destination,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Destination'),
                            items: const [
                              DropdownMenuItem(value: 'MEMBER_WALLET', child: Text('My wallet')),
                              DropdownMenuItem(value: 'MERCHANT', child: Text('Merchant')),
                            ],
                            onChanged: (v) => update(() => destination = v!)),
                      if (destination == 'MERCHANT')
                        TextField(
                            controller: code, maxLength: 20, decoration: const InputDecoration(labelText: 'Merchant code (Lipa Namba)'))
                      else
                        const Text('Destination: your personal wallet'),
                      TextField(controller: reason, maxLength: 240, decoration: const InputDecoration(labelText: 'Purpose of withdrawal')),
                      const Text('Submitting creates a request, not a payment.'),
                    ])),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () {
                            final minor = toMinorUnitsString(amount.text);
                            if (minor == null ||
                                minor.length > 18 ||
                                BigInt.parse(minor) % BigInt.from(100) != BigInt.zero ||
                                (destination == 'MERCHANT' && code.text.trim().length < 3) ||
                                reason.text.trim().isEmpty) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(const SnackBar(content: Text('Enter a valid amount, destination and purpose.')));
                              return;
                            }
                            Navigator.pop(
                                ctx, {'amount': minor, 'destination': destination, 'code': code.text.trim(), 'reason': reason.text.trim()});
                          },
                          child: const Text('Review')),
                    ],
                  )));
      if (!mounted || input == null) return;
      final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('Confirm withdrawal request'),
                content: Text(
                    "${_money(input['amount'])}\nDestination: ${input['destination'] == 'MERCHANT' ? 'Merchant code ${input['code']!}' : 'Your wallet'}\nPurpose: ${input['reason']}\n\n$_rules\nNo money will be released yet."),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Submit request')),
                ],
              ));
      if (!mounted || yes != true) return;
      await AppScope.read(context).circles.requestWithdrawal(widget.goalId,
          amountMinor: input['amount']!,
          destination: input['destination']!,
          merchantCode: input['destination'] == 'MERCHANT' ? input['code'] : null,
          reason: input['reason']);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Withdrawal request submitted. No funds released.')));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      amount.dispose();
      code.dispose();
      reason.dispose();
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _withdrawalDecision(Map<String, dynamic> w, String action) async {
    if (_busy || _loading || _error != null) return;
    setState(() => _busy = true);
    try {
      final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: Text(action == 'cancel'
                    ? 'Cancel withdrawal?'
                    : action == 'approve'
                        ? 'Approve withdrawal?'
                        : 'Reject withdrawal?'),
                content: Text(
                    "Requester: ${_memberName(w['requesterId'])}\nAmount: ${_money(w['amountMinor'])}\nDestination: ${_destination(w)}\nPurpose: ${w['reason'] ?? 'Not specified'}\n\nThis records your decision; it does not release funds."),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
                ],
              ));
      if (!mounted || yes != true) return;
      final api = AppScope.read(context).circles;
      if (action == 'cancel') {
        await api.cancelWithdrawal(w['id'] as String);
      } else {
        await api.decideWithdrawal(w['id'] as String, approve: action == 'approve');
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Decision recorded')));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _authorizeRelease(Map<String, dynamic> w) async {
    if (_busy || _loading || _error != null || !_releaseAllowed(w) || w['status'] != 'APPROVED') return;
    final app = AppScope.read(context);
    if (app.me?.id == null || app.me?.id != w['requesterId']) return;
    if (!_members.any((m) => m['userId'] == app.me?.id && m['acceptedPolicy'] == true)) return;
    final id = w['id'] as String;
    setState(() => _busy = true);
    var attempted = false;
    try {
      final result = await showPinSheet<Map<String, dynamic>>(
        context,
        summary:
            "Authorize with your SUREPESA transaction PIN.\nRelease ${_money(w['amountMinor'])} from ${_funding!['title']} to ${_destination(w)}.\nSimulated internal wallet payment only.",
        submit: (pin) async {
          attempted = true;
          // The backend uses a fixed release key bound to the withdrawal ID.
          final response = await app.circles.executeWithdrawal(id, pin: pin);
          return response;
        },
      );
      if (!mounted) return;
      if (result?['status'] == 'EXECUTED' && result?['transactionId'] != null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Withdrawal confirmed')));
        // A refresh failure must not misrepresent an already confirmed payment.
        try {
          await app.paymentMade();
        } catch (_) {}
      } else if (attempted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Release not confirmed here. Refresh the request before taking further action.')));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Widget _withdrawalCard(Map<String, dynamic> w, String? userId, bool ready, bool accepted) {
    final own = userId != null && userId == w['requesterId'];
    final status = w['status']?.toString() ?? 'UNKNOWN';
    final votes = (w['votes'] as List? ?? []).cast<Map<String, dynamic>>();
    final approved = votes.where((v) => v['decision'] == 'APPROVE').length;
    final voted = votes.any((v) => v['userId'] == userId);
    final designated = (_funding?['approverUserIds'] as List? ?? []).contains(userId);
    final policy = w['policy'];
    final canVote = accepted &&
        !own &&
        !voted &&
        userId != null &&
        status == 'PENDING_APPROVAL' &&
        ((policy == 'JOINT_APPROVAL' && designated) || policy == 'MAJORITY_APPROVAL' || policy == 'DIRECT_PAYMENT');
    final destinationKnown = w['destination'] == 'MEMBER_WALLET' || (w['destination'] == 'MERCHANT' && w['merchant'] != null);
    return SpCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_money(w['amountMinor']), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      Text('Status: ${status.replaceAll('_', ' ').toLowerCase()}'),
      Text('Requested by: ${_memberName(w['requesterId'])}'),
      Text('Destination: ${_destination(w)}'),
      if (w['settlementAgreementId'] != null) const Text('Collective settlement allocation'),
      Text('Purpose: ${w['reason'] ?? 'Not specified'}'),
      Text('Additional approvals: $approved / ${w['approvalsRequired']}'),
      for (final v in votes) Text("${_memberName(v['userId'])}: ${v['decision']}"),
      if (canVote)
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: ready && destinationKnown ? () => _withdrawalDecision(w, 'approve') : null, child: const Text('Approve')),
          OutlinedButton(onPressed: ready ? () => _withdrawalDecision(w, 'reject') : null, child: const Text('Reject')),
        ]),
      if (own && (status == 'PENDING_APPROVAL' || status == 'APPROVED'))
        TextButton(onPressed: ready ? () => _withdrawalDecision(w, 'cancel') : null, child: const Text('Cancel request')),
      if (status == 'APPROVED') ...[
        InfoNotice(
            text: !_releaseAllowed(w)
                ? 'Approved, but release is paused until the relevant hold is resolved.'
                : 'Approved. Only the requester can authorize the release using their SUREPESA transaction PIN.'),
        if (own && accepted)
          FilledButton.icon(
            onPressed: ready && _releaseAllowed(w) && destinationKnown ? () => _authorizeRelease(w) : null,
            icon: const Icon(Icons.lock_outline_rounded),
            label: const Text('Authorize release'),
          ),
      ],
      if (status == 'EXECUTED' && w['transactionId'] != null) Text('Confirmed transaction: ${w['transactionId']}'),
    ]));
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
      body: SafeArea(
          child: RefreshIndicator(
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
            SpCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_error == null ? 'Goal wallet balance' : 'Last retrieved goal wallet balance'),
              Text(_money(f['balanceMinor']), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: ratio),
              Text('Target: ${_money(f['targetAmountMinor'])}'),
              Text('Confirmed contribution records: ${_money(f['confirmedContributionsMinor'])}'),
              const Text('Wallet balance may be lower after withdrawals.'),
            ])),
            const SizedBox(height: 16),
            if (_financialHold)
              InfoNotice(
                  text: f['disputed'] == true
                      ? 'Financial hold active: ${f['openDisputeCount']} open dispute(s). New contributions and releases are paused.'
                      : 'Dispute status unavailable. Financial actions remain paused until verified.'),
            OutlinedButton.icon(
                onPressed: !_busy && !_loading ? _openDisputes : null,
                icon: const Icon(Icons.gavel_rounded),
                label: const Text('Goal disputes & resolution')),
            if (_settlementReserved)
              InfoNotice(
                  text: f['settlementReserved'] == true
                      ? 'Goal funds reserved for collective settlement. Only linked agreed allocations can be released.'
                      : 'Settlement status unavailable. New financial movements remain paused.'),
            if (const {'JOINT_APPROVAL', 'MAJORITY_APPROVAL'}.contains(f['releasePolicy']) || f['settlementReserved'] == true)
              OutlinedButton.icon(
                  onPressed: !_busy && !_loading ? _openSettlements : null,
                  icon: const Icon(Icons.handshake_outlined),
                  label: const Text('Collective settlement')),
            const SizedBox(height: 12),
            Text(_planLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (f['dueDate'] != null) Text("Target date: ${f['dueDate'].toString().split('T').first}"),
            if (f['contributionModel'] == 'GROUP_LUMP_SUM')
              const Text('Voluntary contributions toward a shared target. No fixed member dues.')
            else if (f['planPeriods'] != null)
              Text("Contribution periods: ${f['planPeriods']}"),
            const SizedBox(height: 12),
            const Text('Withdrawal rules', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(_rules),
            if (!accepted && _knownPolicy)
              FilledButton(onPressed: ready ? _accept : null, child: const Text('Review and accept goal plan'))
            else if (accepted && (f['status'] == 'ACTIVE' || _pendingKey != null))
              FilledButton(
                  onPressed: ready && (!_ordinaryHold || _pendingKey != null) ? _contribute : null,
                  child: Text(_pendingKey == null ? 'Contribute' : 'Resume existing contribution attempt')),
            if (_pendingKey != null)
              const InfoNotice(text: 'An earlier payment attempt is unresolved. Resume the same attempt; do not start another.'),
            const SizedBox(height: 16),
            const Text('Withdrawals', style: TextStyle(fontWeight: FontWeight.bold)),
            if (accepted)
              OutlinedButton.icon(
                  onPressed: ready && !_ordinaryHold && balance > BigInt.zero ? _requestRelease : null,
                  icon: const Icon(Icons.outbox_outlined),
                  label: const Text('Request withdrawal')),
            if (_withdrawals.isEmpty) const Text('No withdrawal requests yet'),
            for (final w in _withdrawals) ...[
              _withdrawalCard(w, userId, ready, accepted),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 16),
            const Text('Member commitments', style: TextStyle(fontWeight: FontWeight.bold)),
            for (final m in _members)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(m['name']?.toString() ?? 'Circle member'),
                  subtitle: Text("${m['acceptedPolicy'] == true ? 'Plan accepted' : 'Acceptance pending'}\n"
                      '${_commitmentDescription(m)}'
                      "${m['commitmentMinor'] == null ? '' : "\nDue: ${_money(m['dueMinor'])} · Missed: ${_money(m['missedMinor'])}"}"),
                  trailing: Text(_money(m['paidMinor']))),
          ],
        ]),
      )),
    );
  }
}
