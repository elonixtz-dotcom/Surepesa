import 'package:flutter/material.dart';
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart';
import 'funded_goal_screen.dart';

class ExitSettlementScreen extends StatefulWidget {
  const ExitSettlementScreen({super.key, required this.circleId});
  final String circleId;
  @override
  State<ExitSettlementScreen> createState() => _ExitSettlementScreenState();
}

class _ExitSettlementScreenState extends State<ExitSettlementScreen> {
  Map<String, dynamic>? _data;
  bool _busy = false;
  Object? _error;
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String _money(dynamic amount) => amount == null ? 'Unavailable' :
      formatMinorUnits(amount.toString(), _data?['currencyCode'] as String? ?? 'TZS');

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final data = await AppScope.read(context).circles.exitSettlement(widget.circleId);
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() { _error = e; _data = null; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change({bool? complete, String? requestId}) async {
    if (_busy) return;
    final reason = _reason.text.trim();
    if (complete == null && reason.isEmpty) {
      showError(context, 'Enter a reason for leaving.');
      return;
    }
    setState(() => _busy = true);
    try {
      final api = AppScope.read(context).circles;
      if (complete == null) {
        await api.requestExit(widget.circleId, reason);
        if (mounted) _reason.clear();
      } else {
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(complete ? 'Complete exit?' : 'Cancel exit request?'),
          content: Text(complete ? 'You will leave this Circle. No funds are transferred by this action.' :
            'Your membership continues and your exit request is cancelled.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
          ],
        ));
        if (!mounted || confirmed != true) return;
        final result = await api.resolveExit(widget.circleId, requestId!, complete: complete);
        if (complete && result['status'] == 'COMPLETED' && mounted) {
          Navigator.pop(context, true);
          return;
        }
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final request = data?['request'] as Map<String, dynamic>?;
    final pending = request?['status'] == 'PENDING_SETTLEMENT';
    final goals = (data?['goals'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    return Scaffold(
      appBar: AppBar(title: const Text('Exit & settlement')),
      body: SafeArea(child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(20), children: [
          const InfoNotice(text: 'An exit request does not move money or guarantee a refund. You remain a member until settlement is complete. All funds are simulated.'),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) ...[
            const Text('Settlement information unavailable.'),
            TextButton(onPressed: _busy ? null : _load, child: const Text('Retry')),
          ],
          if (data != null) ...[
            if (pending) const Text('Pending settlement', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            if (data['blocker'] != null) Text(data['blocker'].toString()),
            const SizedBox(height: 16),
            for (final goal in goals) ...[
              SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(goal['title'].toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('Confirmed contributions: ${_money(goal['confirmedContributionMinor'])}'),
                Text('Confirmed personal releases: ${_money(goal['confirmedPersonalReleaseMinor'])}'),
                Text('Group wallet balance: ${_money(goal['goalBalanceMinor'])}'),
                Text('Reserved for withdrawals: ${_money(goal['reservedMinor'])}'),
                if (goal['indicativeOwnAllocationMinor'] != null)
                  Text('Indicative individual allocation: ${_money(goal['indicativeOwnAllocationMinor'])} (not guaranteed)'),
                TextButton(onPressed: _busy ? null : () async {
                  await Navigator.push(context, MaterialPageRoute<void>(
                    builder: (_) => FundedGoalScreen(goalId: goal['goalId'] as String)));
                  if (mounted) await _load();
                }, child: const Text('Review goal and withdrawal rules')),
              ])),
              const SizedBox(height: 12),
            ],
            if (!pending) ...[
              TextField(controller: _reason, enabled: !_busy, maxLength: 240,
                decoration: const InputDecoration(labelText: 'Reason for leaving')),
              FilledButton(onPressed: _busy ? null : () => _change(), child: const Text('Request exit')),
            ] else ...[
              FilledButton(onPressed: !_busy && data['canComplete'] == true ?
                () => _change(complete: true, requestId: request!['id'] as String) : null,
                child: const Text('Complete exit')),
              OutlinedButton(onPressed: _busy ? null : () => _change(complete: false, requestId: request!['id'] as String),
                child: const Text('Cancel exit request')),
            ],
          ],
        ]),
      )),
    );
  }
}
