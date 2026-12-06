import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/pushbill_models.dart';
import '../../widgets/common.dart';
import '../../widgets/feature_journey.dart';
import 'create_pushbill_screen.dart';
import 'pushbill_detail_screen.dart';

class PushBillListScreen extends StatefulWidget {
  const PushBillListScreen({super.key});

  @override
  State<PushBillListScreen> createState() => _PushBillListScreenState();
}

class _PushBillListScreenState extends State<PushBillListScreen> with WidgetsBindingObserver {
  List<PushBillSession>? _items;
  Object? _error;
  String? _next;
  String _tab = 'incoming';
  bool _loading = false;
  bool _foreground = true;
  Timer? _refreshTimer;
  DateTime? _lastRefresh;

  bool _urgent(PushBillSession s) => s.isPayer && s.mode == 'LIVE' && s.state == 'PAYER_NOTIFIED' && s.expiresAt.isAfter(DateTime.now());

  void _startRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_foreground || AppScope.read(context).stage != AppStage.ready || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      setState(() {});
      // Do not discard explicitly loaded older pages.
      if (!_loading) unawaited(_load(automatic: true));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && mounted && AppScope.read(context).stage == AppStage.ready && ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_load(automatic: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _startRefresh();
  }

  Future<void> _load({bool more = false, bool automatic = false}) async {
    if (_loading || (more && _next == null)) return;
    setState(() => _loading = true);
    try {
      final page = await AppScope.read(context).pushBills.list(before: more ? _next : null, limit: 50);
      if (!mounted) return;
      setState(() {
        final byId = <String, PushBillSession>{
          if (more || automatic)
            for (final item in _items ?? <PushBillSession>[]) item.id: item,
          for (final item in page.items) item.id: item,
        };
        _items = byId.values.toList();
        if (!automatic) _next = page.next;
        _lastRefresh = DateTime.now();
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
              IconChip(icon: icon, background: const Color(0xFFE7EEFF), color: pushBillBlue),
              const SizedBox(height: 12),
              Text(mode == 'LIVE' ? 'Live PushBill' : 'Standard PushBill', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(description, style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
              const SizedBox(height: 8),
              const Row(children: [Text('Create'), SizedBox(width: 4), Icon(Icons.arrow_forward_rounded, size: 16)]),
            ],
          ),
        ),
      );

  Future<void> _open(PushBillSession s) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PushBillDetailScreen(sessionId: s.id),
    ));
    if (mounted) await _load();
  }

  String _timeLeft(PushBillSession s) {
    final seconds = s.expiresAt.difference(DateTime.now()).inSeconds.clamp(0, 86400).toInt();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final urgent = (_items ?? <PushBillSession>[]).where(_urgent).toList()..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    final visible = (_items ?? <PushBillSession>[]).where(_matches).toList()
      ..sort((a, b) {
        if (_urgent(a) != _urgent(b)) return _urgent(a) ? -1 : 1;
        if (_tab != 'history' && a.mode != b.mode) return a.mode == 'LIVE' ? -1 : 1;
        return b.createdAt.compareTo(a.createdAt);
      });
    return Theme(
        data: journeyTheme(context, pushBillBlue, const Color(0xFF101B32)),
        child: Scaffold(
          appBar: AppBar(title: const Text('PushBill')),
          body: ColoredBox(
            color: const Color(0xFFF4F7FC),
            child: SafeArea(
              child: RefreshIndicator(
                onRefresh: () => _load(),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  children: [
                    const JourneyHero(
                        title: 'Pay differently.',
                        subtitle: 'Ask someone you trust to pay a merchant or biller directly. Never share your PIN.',
                        icon: Icons.bolt_rounded,
                        accent: pushBillBlue,
                        dark: Color(0xFF101B32),
                        eyebrow: 'SUREPESA / PUSHBILL'),
                    const SizedBox(height: 16),
                    if (_error == null && _lastRefresh != null && DateTime.now().difference(_lastRefresh!) < const Duration(seconds: 10))
                      for (final s in urgent) ...[
                        SpCard(
                          onTap: () => _open(s),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              const Icon(Icons.bolt_rounded),
                              const SizedBox(width: 8),
                              const Expanded(child: Text('Incoming Live PushBill', style: TextStyle(fontWeight: FontWeight.w800))),
                              StatusPill(label: _timeLeft(s), tone: PillTone.warning),
                            ]),
                            const SizedBox(height: 8),
                            Text(s.destinationLabel ?? 'Payment destination'),
                            Text(s.amountFormatted, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            const Text('Respond before expiry. Review the details before authorizing.'),
                            TextButton(onPressed: () => _open(s), child: const Text('Open request')),
                          ]),
                        ),
                        const SizedBox(height: 12),
                      ],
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
                      const JourneyProgress(label: 'Loading your requests…', accent: pushBillBlue)
                    else if (visible.isEmpty && _error == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                            child: Text(
                          _next != null
                              ? 'No matching requests loaded. Load more to check older requests.'
                              : switch (_tab) {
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
                          onTap: () => _open(s),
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
                                  Text(s.destinationLabel ?? 'Payment destination', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text(s.amountFormatted, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  Text('${s.mode == 'LIVE' ? 'Live' : 'Standard'} · ${s.isPayer ? 'Received' : 'Sent'}',
                                      style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
                                  if (!s.isTerminal)
                                    Text('Expires: ${s.expiresAt.toLocal().toString().split('.').first}',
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
                      OutlinedButton(
                          onPressed: _loading ? null : () => _load(more: true), child: Text(_loading ? 'Loading…' : 'Load more requests')),
                  ],
                ),
              ),
            ),
          ),
        ));
  }
}
