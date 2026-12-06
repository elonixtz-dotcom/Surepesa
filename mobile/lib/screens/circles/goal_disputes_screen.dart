import 'package:flutter/material.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart';

class GoalDisputesScreen extends StatefulWidget {
  const GoalDisputesScreen({super.key, required this.goalId});
  final String goalId;
  @override
  State<GoalDisputesScreen> createState() => _GoalDisputesScreenState();
}

class _GoalDisputesScreenState extends State<GoalDisputesScreen> {
  List<Map<String, dynamic>> _disputes = [];
  List<Map<String, dynamic>> _members = [];
  bool _busy = false;
  Object? _error;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  String _name(Object? id) {
    if (id == AppScope.read(context).me?.id) return 'You';
    for (final m in _members) {
      if (m['userId'] == id) return m['name']?.toString() ?? 'Circle member';
    }
    return 'Former or unavailable member';
  }

  List<Map<String, dynamic>> _rows(Object? data) => (data as List? ?? []).cast<Map<String, dynamic>>();

  Future<void> _refresh() async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = AppScope.read(context).circles;
      final disputes = await api.goalDisputes(widget.goalId);
      final funding = await api.goalFunding(widget.goalId);
      if (mounted) {
        setState(() {
          _disputes = disputes;
          _members = _rows(funding['members']);
          _loaded = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askText(String title, String prompt, int limit) async {
    String input = '';
    return showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(title),
              content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(prompt),
                TextField(
                    maxLength: limit,
                    minLines: 3,
                    maxLines: 6,
                    onChanged: (v) => input = v,
                    decoration: const InputDecoration(labelText: 'Details')),
              ])),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                FilledButton(
                    onPressed: () {
                      if (input.trim().isNotEmpty) Navigator.pop(ctx, input.trim());
                    },
                    child: const Text('Submit')),
              ],
            ));
  }

  Future<void> _run(Future<Object?> Function() operation) async {
    if (!mounted || _busy || _error != null) return;
    setState(() => _busy = true);
    try {
      await operation();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _refresh();
  }

  Future<void> _raise() async {
    final reason = await _askText('Register dispute',
        'This pauses new contributions and releases from this goal. Other goals are unaffected. Explain the financial concern.', 1000);
    if (!mounted || reason == null) return;
    await _run(() => AppScope.read(context).circles.raiseDispute(widget.goalId, reason));
  }

  Future<void> _propose(String disputeId) async {
    final terms = await _askText('Propose resolution',
        'Write the agreement for every active member to review. Consent does not authorize a payment or change withdrawal rules.', 2000);
    if (!mounted || terms == null) return;
    await _run(() => AppScope.read(context).circles.proposeDisputeResolution(widget.goalId, disputeId, terms));
  }

  Future<void> _decide(String disputeId, Map<String, dynamic> resolution, bool accept) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(accept ? 'Accept these exact terms?' : 'Reject this proposal?'),
              content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(resolution['terms'].toString()),
                const SizedBox(height: 12),
                Text(accept
                    ? 'Your consent is recorded. All required members must agree before this dispute is resolved. No payment is authorized.'
                    : 'Rejecting cancels this proposal. The dispute and financial hold remain open.'),
              ])),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    await _run(
        () => AppScope.read(context).circles.decideDisputeResolution(widget.goalId, disputeId, resolution['id'] as String, accept: accept));
  }

  Future<void> _withdraw(String disputeId) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Withdraw your complaint?'),
              content: const Text(
                  'This closes your dispute and may lift the goal hold if no other disputes remain. It does not authorize payment.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Withdraw complaint')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    await _run(() => AppScope.read(context).circles.withdrawDispute(widget.goalId, disputeId));
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me?.id;
    final ready = _loaded && !_busy && _error == null;
    final accepted = me != null && _members.any((m) => m['userId'] == me && m['acceptedPolicy'] == true);
    final open = _disputes.where((d) => d['status'] == 'OPEN').length;
    final ownOpen = _disputes.any((d) => d['status'] == 'OPEN' && d['raisedById'] == me);
    return Scaffold(
      appBar: AppBar(title: const Text('Goal disputes')),
      body: SafeArea(
          child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(20), children: [
          const InfoNotice(
              text: 'Dispute resolution does not authorize payments. All existing release policies and PIN checks still apply.'),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            const InfoNotice(text: 'Unable to verify current disputes. Refresh before taking action.'),
            TextButton(onPressed: _busy ? null : _refresh, child: const Text('Refresh')),
          ],
          if (_loaded) ...[
            if (open > 0) InfoNotice(text: '$open open dispute(s). Goal contributions and releases are paused.'),
            if (accepted && !ownOpen) FilledButton(onPressed: ready ? _raise : null, child: const Text('Register dispute')),
            if (!accepted) const Text('Accept the goal rules before registering a financial dispute.'),
            if (_disputes.isEmpty) const Text('No disputes registered.'),
            for (final d in _disputes) ...[
              _disputeCard(d, me, ready),
              const SizedBox(height: 12),
            ],
          ],
        ]),
      )),
    );
  }

  Widget _disputeCard(Map<String, dynamic> d, String? me, bool ready) {
    final id = d['id'] as String;
    final open = d['status'] == 'OPEN';
    final proposals = _rows(d['resolutions']);
    final pending = proposals.any((p) => p['acceptedAt'] == null && p['cancelledAt'] == null);
    return SpCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Dispute: ${d['status']}', style: const TextStyle(fontWeight: FontWeight.bold)),
      Text('Raised by: ${_name(d['raisedById'])}'),
      SelectableText(d['reason'].toString()),
      if (open && !pending) OutlinedButton(onPressed: ready ? () => _propose(id) : null, child: const Text('Propose resolution')),
      for (final p in proposals) ...[
        const Divider(),
        _proposalCard(id, p, me, ready && open),
      ],
      if (open && me != null && me == d['raisedById'])
        TextButton(onPressed: ready ? () => _withdraw(id) : null, child: const Text('Withdraw my dispute')),
    ]));
  }

  Widget _proposalCard(String disputeId, Map<String, dynamic> p, String? me, bool ready) {
    final consents = _rows(p['consents']);
    final count = consents.where((v) => v['acceptedAt'] != null).length;
    final pending = p['acceptedAt'] == null && p['cancelledAt'] == null;
    final mine = consents.where((v) => v['userId'] == me).toList();
    final eligible = mine.isNotEmpty && me != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
          p['acceptedAt'] != null
              ? 'Agreed resolution'
              : p['cancelledAt'] != null
                  ? 'Cancelled proposal'
                  : 'Pending resolution',
          style: const TextStyle(fontWeight: FontWeight.bold)),
      Text('Proposed by: ${_name(p['proposedBy'])}'),
      SelectableText(p['terms'].toString()),
      const SizedBox(height: 8),
      Text('$count of ${consents.length} required members accepted'),
      LinearProgressIndicator(value: consents.isEmpty ? 0 : count / consents.length),
      for (final v in consents)
        ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(_name(v['userId'])),
            trailing: Text(v['acceptedAt'] == null ? 'Pending' : 'Accepted')),
      if (pending && eligible)
        Wrap(spacing: 8, children: [
          FilledButton(
              onPressed: ready && mine.first['acceptedAt'] == null ? () => _decide(disputeId, p, true) : null,
              child: const Text('Accept terms')),
          OutlinedButton(onPressed: ready ? () => _decide(disputeId, p, false) : null, child: const Text('Reject proposal')),
        ]),
    ]);
  }
}
