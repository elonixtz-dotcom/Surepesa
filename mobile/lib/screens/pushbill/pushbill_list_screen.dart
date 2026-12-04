import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/pushbill_models.dart';
import '../../widgets/common.dart';
import 'create_pushbill_screen.dart';
import 'pushbill_detail_screen.dart';

/// PushBill ★ home: open requests (sent and received) and the entry point for a new one.
class PushBillListScreen extends StatefulWidget {
  const PushBillListScreen({super.key});

  @override
  State<PushBillListScreen> createState() => _PushBillListScreenState();
}

class _PushBillListScreenState extends State<PushBillListScreen> {
  List<PushBillSession>? _items;
  List<PushBillSession> _incoming = const [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = AppScope.read(context).pushBills;
      final (page, incoming) = await (api.list(), api.incoming()).wait;
      if (mounted) {
        setState(() {
          // Open requests for me to pay sit in their own section, so drop them from the history.
          final open = {for (final s in incoming) s.id};
          _incoming = incoming;
          _items = page.items.where((s) => !open.contains(s.id)).toList();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  (String, PillTone) _statusOf(PushBillSession s) => switch (s.state) {
        'PAID' => ('Paid', PillTone.positive),
        'DECLINED' || 'NO_ANSWER' || 'MISMATCH' || 'PAYMENT_FAILED' => ('Failed', PillTone.negative),
        'EXPIRED' || 'CANCELLED' => ('Closed', PillTone.neutral),
        _ => ('In progress', PillTone.warning),
      };

  Widget _tile(PushBillSession s, {bool highlight = false}) => SpCard(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => PushBillDetailScreen(sessionId: s.id)))
            .then((_) => _load()),
        child: Row(
          children: [
            IconChip(
              icon: s.isPayer ? Icons.call_received_rounded : Icons.call_made_rounded,
              background: s.isPayer ? SpColors.infoSoft : SpColors.mint,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.destinationLabel ?? 'Merchant', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${s.amountFormatted} · ${s.isPayer ? 'they ask you' : 'you asked'}'
                    '${highlight ? ' · until ${formatShortDateTime(s.expiresAt.toLocal())}' : ''}',
                    style: const TextStyle(color: SpColors.ink2, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            highlight
                ? const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted)
                : StatusPill(label: _statusOf(s).$1, tone: _statusOf(s).$2),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PushBill')),
      body: GradientBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
              children: [
                const InfoNotice(
                  text: 'Ask another SurePesa user to pay a merchant, agent or bill for you. They see the verified details and pay with their own PIN.',
                ),
                const SizedBox(height: 16),
                if (_incoming.isNotEmpty) ...[
                  Row(children: [
                    const Expanded(child: SectionHeader(title: 'Waiting for you')),
                    StatusPill(label: '${_incoming.length}', tone: PillTone.warning),
                  ]),
                  const SizedBox(height: 8),
                  for (final s in _incoming) ...[
                    _tile(s, highlight: true),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                  const SectionHeader(title: 'History'),
                  const SizedBox(height: 8),
                ],
                if (_error != null)
                  InfoNotice(tone: PillTone.negative, text: _error.toString())
                else if (_items == null)
                  const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
                else if (_items!.isEmpty && _incoming.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: Text('No requests yet', style: TextStyle(color: SpColors.ink2))),
                  )
                else
                  for (final s in _items!) ...[
                    _tile(s),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const CreatePushBillScreen()))
            .then((_) => _load()),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New request'),
      ),
    );
  }
}
