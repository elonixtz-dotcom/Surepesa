import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/funds.dart';
import '../../state/pushbill_models.dart';
import '../../widgets/common.dart';
import '../../widgets/feature_journey.dart';
import 'package:flutter/services.dart';
import '../pay/pay_widgets.dart';
import '../pay/pin_sheet.dart';

/// Live PushBill session: status, and the actions the signed-in user's role allows.
/// Polls while the session is active so both sides see the call progress.
class PushBillDetailScreen extends StatefulWidget {
  const PushBillDetailScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<PushBillDetailScreen> createState() => _PushBillDetailScreenState();
}

class _PushBillDetailScreenState extends State<PushBillDetailScreen> {
  PushBillSession? _session;
  Object? _error;
  bool _busy = false;
  Timer? _poll;
  Timer? _clock;
  bool _loading = false;
  String? _authorizationKey;

  bool _awaitingResponse(PushBillSession s) => const {
        'PAYER_NOTIFIED',
        'CALL_REQUESTED',
        'CALLING',
        'CALL_CONNECTED',
        'BOTH_PARTIES_CONFIRMED',
        'AWAITING_PAYER_AUTH',
      }.contains(s.state);

  String _remaining(PushBillSession s) {
    final remaining = s.expiresAt.difference(DateTime.now());
    if (remaining.isNegative || remaining == Duration.zero) return '00:00';
    final seconds = (remaining.inMilliseconds + 999) ~/ 1000;
    final hours = seconds ~/ 3600;
    final minutes = (seconds ~/ 60) % 60;
    final sec = seconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = sec.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _session != null && _awaitingResponse(_session!)) setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _loading || _busy) return;
    _loading = true;
    _poll?.cancel();
    try {
      final app = AppScope.read(context);
      final session = await app.pushBills.get(widget.sessionId);
      if (!mounted || _busy) return;
      final becamePaid = session.state == 'PAID' && _session?.state != 'PAID';
      setState(() {
        _session = session;
        _error = null;
      });
      if (becamePaid && session.isPayer) await app.paymentMade();
      if (becamePaid && mounted) HapticFeedback.lightImpact();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _loading = false;
      if (mounted && !_busy && (_session == null || !_session!.isTerminal || _error != null)) {
        _poll = Timer(Duration(seconds: _error != null ? 10 : (_session?.mode == 'LIVE' ? 2 : 5)), _load);
      }
    }
  }

  Future<void> _act(Future<PushBillSession> Function() action) async {
    if (!mounted || _busy) return;
    final app = AppScope.read(context);
    _poll?.cancel();
    setState(() => _busy = true);
    try {
      final session = await action();
      if (session.state == 'PAID') await app.paymentMade();
      if (mounted) setState(() => _session = session);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _load();
      }
    }
  }

  Future<void> _authorize(PushBillSession s) async {
    if (!mounted || _busy || _error != null || !s.hasReviewableBill || !s.expiresAt.isAfter(DateTime.now())) return;
    final app = AppScope.read(context);
    // The payer pays from their own wallet: stop here if it can't cover the total, fee included.
    final total = s.totalFormatted?.replaceAll(RegExp(r'[^0-9.]'), '') ?? s.amountValue;
    final short =
        shortfallMessage(app.me?.walletIn('TZS'), minorUnits(total) == null ? s.amountValue : total, includingFee: s.feeFormatted != null);
    if (short != null) {
      HapticFeedback.mediumImpact();
      showError(context, short);
      return;
    }
    final idempotencyKey = _authorizationKey ??= newIdempotencyKey();
    _poll?.cancel();
    setState(() => _busy = true);
    try {
      final result = await showPinSheet<PushBillSession>(
        context,
        summary: s.feeFormatted != null
            ? 'Pay ${s.totalFormatted ?? s.amountFormatted} to ${s.destinationLabel ?? 'this merchant'}\nAmount ${s.amountFormatted} · Fee ${s.feeFormatted}'
            : 'Pay ${s.amountFormatted} to ${s.destinationLabel ?? 'this merchant'}',
        submit: (pin) => app.pushBills.authorize(s.id, pin: pin, idempotencyKey: idempotencyKey),
      );
      if (result != null) {
        if (result.state == 'PAID') await app.paymentMade();
        if (mounted) setState(() => _session = result);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _load();
      }
    }
  }

  (String, PillTone, IconData) _statusOf(PushBillSession s) => switch (s.state) {
        'PAID' => ('Paid', PillTone.positive, Icons.check_circle_outline_rounded),
        'PAYER_NOTIFIED' => ('Waiting for payer', PillTone.info, Icons.notifications_outlined),
        'CALL_REQUESTED' => ('Call requested', PillTone.info, Icons.phone_outlined),
        'CALLING' => ('Calling both of you…', PillTone.warning, Icons.phone_in_talk_outlined),
        'CALL_CONNECTED' => ('On the call — confirm the details', PillTone.warning, Icons.phone_in_talk_rounded),
        'AWAITING_PAYER_AUTH' => ('Waiting for payer authorisation', PillTone.warning, Icons.lock_outline_rounded),
        'PAYMENT_PROCESSING' => ('Processing payment', PillTone.warning, Icons.sync_rounded),
        'PAYMENT_UNKNOWN' || 'REVIEW_REQUIRED' => ('Verifying payment', PillTone.warning, Icons.sync_rounded),
        'CALL_FAILED' => ('Call failed', PillTone.negative, Icons.phone_missed_rounded),
        'DECLINED' => ('Declined', PillTone.negative, Icons.block_rounded),
        'NO_ANSWER' => ('No answer', PillTone.negative, Icons.phone_missed_rounded),
        'MISMATCH' => ('Details did not match', PillTone.negative, Icons.error_outline_rounded),
        'EXPIRED' => ('Expired', PillTone.neutral, Icons.schedule_rounded),
        'CANCELLED' => ('Cancelled', PillTone.neutral, Icons.cancel_outlined),
        'PAYMENT_FAILED' => ('Payment failed', PillTone.negative, Icons.error_outline_rounded),
        _ => ('Request created', PillTone.info, Icons.receipt_long_outlined),
      };

  Widget _verifiedBillCard(PushBillSession s) {
    final bill = s.bill;
    if (!s.hasReviewableBill || bill == null) {
      return const InfoNotice(
          tone: PillTone.negative,
          text: 'Verified bill details are unavailable or changed. Do not pay this request. Refresh or ask for a newly verified request.');
    }
    return SpCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.verified_user_outlined),
        SizedBox(width: 8),
        Expanded(child: Text('Verified bill details', style: TextStyle(fontWeight: FontWeight.bold))),
      ]),
      const SizedBox(height: 12),
      DetailRow(label: 'Institution', value: bill.institution),
      DetailRow(label: 'Control number', value: bill.reference),
      if (bill.beneficiary != null) DetailRow(label: 'Beneficiary', value: bill.beneficiary!),
      if (bill.description != null) DetailRow(label: 'Bill purpose', value: bill.description!),
      DetailRow(label: 'Payment terms', value: bill.amountType == 'FIXED' ? 'Fixed amount' : 'Flexible amount'),
      if (bill.amount != null) DetailRow(label: 'Bill amount', value: bill.amount!),
      if (bill.minimum != null) DetailRow(label: 'Minimum', value: bill.minimum!),
      if (bill.maximum != null) DetailRow(label: 'Maximum', value: bill.maximum!),
      DetailRow(label: 'Requested payment', value: s.amountFormatted, bold: true),
      if (bill.validUntil != null) DetailRow(label: 'Bill valid until', value: bill.validUntil!.toLocal().toString().split('.').first),
      if (bill.verifiedAt != null) DetailRow(label: 'Verified at', value: bill.verifiedAt!.toLocal().toString().split('.').first),
      const SizedBox(height: 8),
      const InfoNotice(
          text: 'These bill details are shared by both participants. Payment goes directly to the verified collection destination.'),
    ]));
  }

  List<Widget> _actions(PushBillSession s) {
    final api = AppScope.read(context).pushBills;
    if (_awaitingResponse(s) && !s.expiresAt.isAfter(DateTime.now())) {
      return [const InfoNotice(text: 'The response window has ended. Checking the final request status.')];
    }
    return [
      if (s.isPayer && s.state == 'PAYER_NOTIFIED') ...[
        if (s.hasReviewableBill)
          BusyButton(
              label: s.mode == 'STANDARD' || s.canReviewWithoutCall ? 'Review payment' : 'Accept and continue to call',
              busy: _busy,
              onPressed: () => _act(() => s.mode == 'STANDARD' || s.canReviewWithoutCall ? api.review(s.id) : api.accept(s.id))),
        const SizedBox(height: 10),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: _busy ? null : () => _act(() => api.decline(s.id)),
          child: const Text('Decline'),
        ),
      ],
      if (s.hasReviewableBill && s.state == 'CALL_REQUESTED')
        BusyButton(label: 'Start the phone call', busy: _busy, onPressed: () => _act(() => api.startCall(s.id))),
      if (s.hasReviewableBill && s.state == 'CALL_CONNECTED') ...[
        BusyButton(
          label: 'Details are correct',
          busy: _busy,
          onPressed: () => _act(() => api.confirm(s.id, result: 'CONFIRMED')),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54), foregroundColor: SpColors.negative),
          onPressed: _busy ? null : () => _act(() => api.confirm(s.id, result: 'MISMATCH')),
          child: const Text("Details don't match"),
        ),
      ],
      if (s.isPayer && s.state == 'AWAITING_PAYER_AUTH') ...[
        if (s.hasReviewableBill) BusyButton(label: 'Authorise payment', busy: _busy, onPressed: () => _authorize(s)),
        const SizedBox(height: 10),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: _busy ? null : () => _act(() => api.decline(s.id)),
          child: const Text('Decline'),
        ),
      ],
      if (!s.isPayer &&
          const {'CREATED', 'DESTINATION_VERIFIED', 'PAYER_SELECTED', 'PAYER_NOTIFIED', 'CALL_REQUESTED', 'CALLING', 'AWAITING_PAYER_AUTH'}
              .contains(s.state))
        TextButton(onPressed: _busy ? null : () => _act(() => api.cancel(s.id)), child: const Text('Cancel request')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final live = s?.mode == 'LIVE';
    final accent = live ? const Color(0xFF2761A8) : pushBillBlue;
    return Theme(
        data: journeyTheme(context, accent, const Color(0xFF101B32)),
        child: PayScaffold(
          title: 'PushBill',
          children: [
            if (_error != null) ...[
              const InfoNotice(
                  tone: PillTone.negative,
                  text: 'Unable to refresh request status. Do not retry a payment until its outcome is confirmed.'),
              TextButton(onPressed: _busy ? null : _load, child: const Text('Refresh status')),
            ] else if (s == null)
              JourneyProgress(label: 'Checking request status…', accent: accent)
            else ...[
              if (_busy ||
                  const {'PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN', 'REVIEW_REQUIRED'}.contains(s.state) ||
                  (live && _awaitingResponse(s) && s.expiresAt.isAfter(DateTime.now()))) ...[
                JourneyProgress(
                    label: _busy ? 'Processing your action…' : _statusOf(s).$1,
                    accent: accent,
                    icon: live ? Icons.wifi_tethering_rounded : Icons.sync_rounded),
                const SizedBox(height: 12),
              ] else if (s.state == 'PAID') ...[
                const JourneyHero(
                    title: 'Payment complete.',
                    subtitle: 'Your receipt is ready in transaction history.',
                    icon: Icons.check_circle_outline_rounded,
                    accent: Color(0xFF13765D),
                    dark: Color(0xFF103C34),
                    eyebrow: 'SUREPESA / CONFIRMED'),
                const SizedBox(height: 12),
              ] else if (!live && _awaitingResponse(s)) ...[
                JourneyHero(
                    title: 'Request pending.',
                    subtitle: 'The payer can review before the request expires.',
                    icon: Icons.schedule_rounded,
                    accent: accent,
                    dark: const Color(0xFF101B32),
                    eyebrow: 'SUREPESA / STANDARD'),
                const SizedBox(height: 12),
              ],
              SpCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(s.amountFormatted,
                              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                        ),
                        StatusPill(label: _statusOf(s).$1, tone: _statusOf(s).$2, icon: _statusOf(s).$3),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(s.mode == 'STANDARD' ? 'Standard PushBill' : 'Live PushBill'),
                    if (_awaitingResponse(s)) ...[
                      const SizedBox(height: 10),
                      Text(s.mode == 'LIVE' ? 'Time to respond' : 'Request validity'),
                      Text(_remaining(s), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                      Text('Expires: ${s.expiresAt.toLocal().toString().split('.').first}'),
                    ],
                    Text('To ${s.destinationLabel ?? 'merchant'} · ${s.reference}', style: const TextStyle(color: SpColors.ink2)),
                    if (s.note != null) ...[
                      const SizedBox(height: 4),
                      Text('“${s.note}”', style: const TextStyle(color: SpColors.inkMuted)),
                    ],
                    if (s.isPayer && !s.isTerminal && s.feeFormatted != null) ...[
                      const SizedBox(height: 10),
                      DetailRow(label: 'Fee', value: s.feeFormatted!),
                      DetailRow(label: 'Total you pay', value: s.totalFormatted ?? s.amountFormatted, bold: true),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (s.destinationKind == 'CONTROL_NUMBER') ...[
                _verifiedBillCard(s),
                const SizedBox(height: 14),
              ],
              if (s.state == 'CALL_CONNECTED' || s.state == 'CALLING')
                const InfoNotice(
                  icon: Icons.shield_outlined,
                  text:
                      'Talk it through on the call, then confirm here. Never say your PIN out loud — SurePesa will never ask for it on a call.',
                )
              else if (s.state == 'AWAITING_PAYER_AUTH' && s.isPayer)
                const InfoNotice(
                  text: 'Check the destination and amount, then authorise with your PIN.',
                )
              else if (const {'PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN', 'REVIEW_REQUIRED'}.contains(s.state))
                const InfoNotice(text: 'Your payment outcome is being verified. Do not pay again while this request is unresolved.')
              else if (s.state == 'PAID')
                const InfoNotice(
                  tone: PillTone.positive,
                  icon: Icons.check_circle_outline_rounded,
                  text: 'Paid. The receipt is in your transaction history.',
                ),
              const SizedBox(height: 14),
              ..._actions(s),
            ],
          ],
        ));
  }
}
