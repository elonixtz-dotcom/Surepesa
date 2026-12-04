import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/pushbill_models.dart';
import '../../widgets/common.dart';
import 'create_pushbill_screen.dart';
import 'pushbill_detail_screen.dart';

class PushBillListScreen extends StatefulWidget {
  const PushBillListScreen({super.key});

  @override
  State<PushBillListScreen> createState() => _PushBillListScreenState();
}

class _PushBillListScreenState extends State<PushBillListScreen> {
  List<PushBillSession>? _items;
  Object? _error;
  String? _next;
  String _tab = 'incoming';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading || (more && _next == null)) return;
    setState(() => _loading = true);
    try {
      final page = await AppScope.read(context).pushBills.list(before: more ? _next : null, limit: 50);
      if (!mounted) return;
      setState(() {
        final byId = <String, PushBillSession>{
          if (more) for (final item in _items ?? <PushBillSession>[]) item.id: item,
          for (final item in page.items) item.id: item,
        };
        _items = byId.values.toList();
        _next = page.next;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _matches(PushBillSession s) {
    if (_tab == 'history') return s.isTerminal;
    return !s.isTerminal && (_tab == 'incoming' ? s.isPayer : !s.isPayer);
  }

  (String, PillTone) _statusOf(PushBillSession s) => switch (s.state) {
        'PAID' => ('Paid', PillTone.positive),
        'DECLINED' => ('Declined', PillTone.negative),
        'NO_ANSWER' => ('No answer', PillTone.neutral),
        'CALL_FAILED' => ('Call failed', PillTone.negative),
        'MISMATCH' => ('Details changed', PillTone.negative),
        'PAYMENT_FAILED' => ('Failed', PillTone.negative),
        'EXPIRED' => ('Expired', PillTone.neutral),
        'CANCELLED' => ('Cancelled', PillTone.neutral),
        'PAYMENT_PROCESSING' || 'PAYMENT_UNKNOWN' || 'REVIEW_REQUIRED' => ('Checking payment', PillTone.warning),
        'AWAITING_PAYER_AUTH' => ('Awaiting approval', PillTone.warning),
        'PAYER_NOTIFIED' => (s.isPayer ? 'Review request' : 'Awaiting payer', PillTone.info),
        _ => ('In progress', PillTone.warning),
      };

  Future<void> _create(String mode) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CreatePushBillScreen(initialMode: mode),
    ));
    if (mounted) {
      setState(() => _tab = 'sent');
      await _load();
    }
  }

  Widget _entry(String mode, String description, IconData icon) => Expanded(
    child: SpCard(
      onTap: () => _create(mode),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconChip(icon: icon, background: mode == 'LIVE' ? SpColors.infoSoft : SpColors.mint),
          const SizedBox(height: 12),
          Text(mode == 'LIVE' ? 'Live PushBill' : 'Standard PushBill',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(description, style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
          const SizedBox(height: 8),
          const Row(children: [Text('Create'), SizedBox(width: 4), Icon(Icons.arrow_forward_rounded, size: 16)]),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final visible = (_items ?? <PushBillSession>[]).where(_matches).toList()
      ..sort((a, b) {
        if (_tab != 'history' && a.mode != b.mode) return a.mode == 'LIVE' ? -1 : 1;
        return b.createdAt.compareTo(a.createdAt);
      });
    return Scaffold(
      appBar: AppBar(title: const Text('PushBill')),
      body: GradientBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: () => _load(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                const Text('Ask someone to pay', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                const Text('Request a direct payment to a merchant or biller. You never need to share your PIN.'),
                const SizedBox(height: 16),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _entry('LIVE', 'For payments needed now.', Icons.bolt_rounded),
                  const SizedBox(width: 10),
                  _entry('STANDARD', 'Let the payer respond later.', Icons.schedule_rounded),
                ]),
                const SizedBox(height: 24),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'incoming', label: Text('Incoming')),
                    ButtonSegment(value: 'sent', label: Text('Sent')),
                    ButtonSegment(value: 'history', label: Text('History')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  InfoNotice(tone: PillTone.negative, text: _error.toString()),
                  TextButton(onPressed: _loading ? null : () => _load(), child: const Text('Retry')),
                ],
                if (_items == null && _loading)
                  const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
                else if (visible.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: Text(
                      _next != null ? 'No matching requests loaded. Load more to check older requests.' :
                      switch (_tab) {
                        'incoming' => 'No incoming requests',
                        'sent' => 'No active sent requests',
                        _ => 'No completed or closed requests',
                      },
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: SpColors.ink2),
                    )),
                  )
                else
                  for (final s in visible) ...[
                    SpCard(
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PushBillDetailScreen(sessionId: s.id)));
                        if (mounted) await _load();
                      },
                      child: Row(
                        children: [
                          IconChip(
                            icon: s.isPayer ? Icons.call_received_rounded : Icons.call_made_rounded,
                            background: s.isPayer ? SpColors.infoSoft : SpColors.mint,
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.destinationLabel ?? 'Payment destination', style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(s.amountFormatted, style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text('${s.mode == 'LIVE' ? 'Live' : 'Standard'} · ${s.isPayer ? 'Received' : 'Sent'}',
                                  style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
                              if (!s.isTerminal) Text('Expires: ${s.expiresAt.toLocal().toString().split('.').first}',
                                  style: const TextStyle(color: SpColors.ink2, fontSize: 12)),
                              const SizedBox(height: 6),
                              StatusPill(label: _statusOf(s).$1, tone: _statusOf(s).$2),
                            ],
                          )),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                if (_next != null)
                  OutlinedButton(onPressed: _loading ? null : () => _load(more: true), child: Text(_loading ? 'Loading…' : 'Load more requests')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
