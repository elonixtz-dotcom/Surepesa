import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import '../pay/pin_sheet.dart';

/// A funded Circle goal: the money held in the goal wallet, milestones, who has paid, and the
/// release requests members vote on. Every movement of money needs the mover's PIN.
class FundedGoalScreen extends StatefulWidget {
  const FundedGoalScreen({super.key, required this.goalId, required this.circleName, this.memberNames = const {}});

  final String goalId;
  final String circleName;

  /// userId → display name, from the Circle's member list.
  final Map<String, String> memberNames;

  @override
  State<FundedGoalScreen> createState() => _FundedGoalScreenState();
}

class _FundedGoalScreenState extends State<FundedGoalScreen> {
  GoalFunding? _f;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final f = await AppScope.read(context).circles.funding(widget.goalId);
      if (mounted) setState(() => (_f = f, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String get _me => AppScope.read(context).me?.id ?? '';

  String _name(String userId, [String? fallback]) =>
      userId == _me ? 'You' : (fallback ?? widget.memberNames[userId] ?? 'Member ${userId.substring(0, 4)}');

  String _money(String minor) => formatMinorUnits(minor, _f?.currencyCode ?? 'TZS');

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<String?> _askAmount({required String title, required String action, bool withReason = false, bool merchant = false}) async {
    final amount = TextEditingController();
    final extra = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (TZS)'),
          ),
          if (withReason || merchant)
            TextField(
              controller: extra,
              decoration: InputDecoration(labelText: merchant ? 'Merchant code (Lipa Namba)' : 'Reason (optional)'),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    if (ok != true) return null;
    final minor = toMinorUnitsString(amount.text);
    if (minor == null) {
      if (mounted) showError(context, 'Enter a valid amount');
      return null;
    }
    return '$minor|${extra.text.trim()}';
  }

  Future<void> _contribute() async {
    final input = await _askAmount(title: 'Add money to ${_f!.title}', action: 'Continue');
    if (input == null || !mounted) return;
    final minor = input.split('|').first;
    final app = AppScope.read(context);
    final key = newIdempotencyKey();
    final done = await showPinSheet<String>(
      context,
      summary: 'Move ${_money(minor)} from your wallet into "${_f!.title}"',
      submit: (pin) => app.circles.contributeFunded(widget.goalId, amountMinor: minor, pin: pin, idempotencyKey: key),
    );
    if (done != null) {
      await app.paymentMade();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_money(minor)} added to the goal')));
      await _load();
    }
  }

  Future<void> _requestRelease() async {
    final policy = _f!.releasePolicy;
    final merchant = policy == 'DIRECT_PAYMENT';
    final input = await _askAmount(
      title: merchant ? 'Pay a merchant from the goal' : 'Request a withdrawal',
      action: 'Request',
      withReason: !merchant,
      merchant: merchant,
    );
    if (input == null || !mounted) return;
    final [minor, extra] = input.split('|');
    await _run(() => AppScope.read(context).circles.requestWithdrawal(
          widget.goalId,
          amountMinor: minor,
          destination: merchant ? 'MERCHANT' : 'MEMBER_WALLET',
          merchantCode: merchant ? extra : null,
          reason: merchant ? null : extra,
        ));
  }

  Future<void> _execute(CircleWithdrawalView w) async {
    final app = AppScope.read(context);
    final done = await showPinSheet<CircleWithdrawalView>(
      context,
      summary: w.destination == 'MERCHANT' ? 'Pay ${_money(w.amountMinor)} from the goal to the merchant' : 'Move ${_money(w.amountMinor)} from the goal to your wallet',
      submit: (pin) => app.circles.executeWithdrawal(w.id, pin),
    );
    if (done != null) {
      await app.paymentMade();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _f;
    final me = f?.members.where((m) => m.userId == _me).firstOrNull;
    final accepted = me?.acceptedPolicy ?? false;
    final open = f?.withdrawals.where((w) => w.isOpen).toList() ?? const <CircleWithdrawalView>[];
    final past = f?.withdrawals.where((w) => !w.isOpen).toList() ?? const <CircleWithdrawalView>[];
    return PayScaffold(
      title: f?.title ?? 'Goal',
      bottom: f == null
          ? null
          : !accepted
              ? BusyButton(label: 'I agree to these rules', busy: _busy, onPressed: () => _run(() => AppScope.read(context).circles.acceptPolicy(widget.goalId)))
              : Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                      onPressed: _busy || f.balanceMinor == '0' ? null : _requestRelease,
                      child: Text(f.releasePolicy == 'DIRECT_PAYMENT' ? 'Pay merchant' : 'Withdraw'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: BusyButton(label: 'Add money', busy: _busy, onPressed: _contribute)),
                ]),
      children: [
        if (_error != null && f == null)
          InfoNotice(tone: PillTone.negative, text: _error.toString())
        else if (f == null)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
        else ...[
          _BalanceHero(funding: f, circleName: widget.circleName),
          const SizedBox(height: 14),
          SpCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Release rules', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: SpColors.ink2)),
              const SizedBox(height: 6),
              Text(releasePolicyLabel(f.releasePolicy), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (f.approverUserIds.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('Approvers: ${f.approverUserIds.map(_name).join(', ')}', style: const TextStyle(fontSize: 12.5, color: SpColors.ink2)),
              ],
              if (!accepted) ...[
                const SizedBox(height: 10),
                const InfoNotice(
                  icon: Icons.gavel_rounded,
                  tone: PillTone.warning,
                  text: 'Agree to the rules before you add money. If the organiser changes them, you will be asked again.',
                ),
              ],
            ]),
          ),
          if (open.isNotEmpty) ...[
            const SizedBox(height: 18),
            const SectionHeader(title: 'Waiting for a decision'),
            const SizedBox(height: 8),
            for (final w in open) ...[
              _WithdrawalCard(
                w: w,
                requester: _name(w.requesterId),
                money: _money(w.amountMinor),
                mine: w.requesterId == _me,
                myVote: w.votes[_me],
                busy: _busy,
                onVote: (approve) => _run(() => AppScope.read(context).circles.voteWithdrawal(w.id, approve: approve)),
                onExecute: () => _execute(w),
                onCancel: () => _run(() => AppScope.read(context).circles.cancelWithdrawal(w.id)),
              ),
              const SizedBox(height: 10),
            ],
          ],
          const SizedBox(height: 18),
          const SectionHeader(title: 'Members'),
          const SizedBox(height: 8),
          SpCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < f.members.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 64),
                ListTile(
                  leading: InitialsAvatar(name: _name(f.members[i].userId, f.members[i].name)),
                  title: Text(_name(f.members[i].userId, f.members[i].name), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  subtitle: Text(
                    [
                      if (BigInt.parse(f.members[i].dueMinor) > BigInt.zero) 'Due ${_money(f.members[i].dueMinor)}',
                      if (BigInt.parse(f.members[i].missedMinor) > BigInt.zero) 'Missed ${_money(f.members[i].missedMinor)}',
                      if (!f.members[i].acceptedPolicy) 'Has not agreed to the rules',
                    ].join(' · ').ifEmpty('Up to date'),
                    style: TextStyle(
                      fontSize: 12,
                      color: BigInt.parse(f.members[i].missedMinor) > BigInt.zero ? SpColors.negative : SpColors.inkMuted,
                    ),
                  ),
                  trailing: Text(_money(f.members[i].paidMinor), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ]),
          ),
          if (past.isNotEmpty) ...[
            const SizedBox(height: 18),
            const SectionHeader(title: 'Past withdrawals'),
            const SizedBox(height: 8),
            for (final w in past)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${_money(w.amountMinor)} · ${_name(w.requesterId)}', style: const TextStyle(fontSize: 14)),
                subtitle: Text(formatShortDateTime(w.createdAt.toLocal()), style: const TextStyle(fontSize: 12)),
                trailing: StatusPill(
                  label: w.status[0] + w.status.substring(1).toLowerCase().replaceAll('_', ' '),
                  tone: w.status == 'EXECUTED' ? PillTone.positive : PillTone.neutral,
                ),
              ),
          ],
          const SizedBox(height: 14),
          const InfoNotice(
            icon: Icons.science_outlined,
            tone: PillTone.neutral,
            text: 'Test environment: goal money is held in a simulated account. No real money moves.',
          ),
        ],
      ],
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Goal balance with a glowing progress ring and milestone ticks.
class _BalanceHero extends StatelessWidget {
  const _BalanceHero({required this.funding, required this.circleName});

  final GoalFunding funding;
  final String circleName;

  @override
  Widget build(BuildContext context) {
    final f = funding;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(SpRadii.hero),
        gradient: const LinearGradient(colors: [SpColors.teal, Color(0xFF0B3B36)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        boxShadow: [BoxShadow(color: SpColors.teal.withValues(alpha: 0.28), blurRadius: 28, offset: const Offset(0, 12))],
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(circleName, style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            const Text('In the goal', style: TextStyle(color: Colors.white70, fontSize: 12)),
            Text(formatMinorUnits(f.balanceMinor, f.currencyCode),
                style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
            const SizedBox(height: 6),
            Text('Target ${formatMinorUnits(f.targetMinor, f.currencyCode)}',
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
            Text(
              BigInt.parse(f.remainingMinor) > BigInt.zero ? '${formatMinorUnits(f.remainingMinor, f.currencyCode)} to go' : 'Target reached',
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ]),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: f.ratio.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (_, v, __) => SizedBox(
            width: 92,
            height: 92,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox.expand(
                child: CircularProgressIndicator(
                  value: v,
                  strokeWidth: 9,
                  strokeCap: StrokeCap.round,
                  backgroundColor: Colors.white24,
                  color: Colors.white,
                ),
              ),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${(v * 100).round()}%', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
                if (f.milestone > 0)
                  Text('${f.milestone}% milestone', style: const TextStyle(color: Colors.white70, fontSize: 9.5)),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _WithdrawalCard extends StatelessWidget {
  const _WithdrawalCard({
    required this.w,
    required this.requester,
    required this.money,
    required this.mine,
    required this.myVote,
    required this.busy,
    required this.onVote,
    required this.onExecute,
    required this.onCancel,
  });

  final CircleWithdrawalView w;
  final String requester;
  final String money;
  final bool mine;
  final String? myVote;
  final bool busy;
  final ValueChanged<bool> onVote;
  final VoidCallback onExecute;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final approved = w.status == 'APPROVED';
    return SpCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(money, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
          StatusPill(
            label: approved ? 'Approved' : '${w.approvals} of ${w.approvalsRequired} approvals',
            tone: approved ? PillTone.positive : PillTone.warning,
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          '$requester · ${w.destination == 'MERCHANT' ? 'to a merchant' : 'to their wallet'}${w.reason != null ? ' · “${w.reason}”' : ''}',
          style: const TextStyle(color: SpColors.ink2, fontSize: 13),
        ),
        const SizedBox(height: 12),
        if (mine && approved)
          BusyButton(label: 'Authorise with PIN', busy: busy, onPressed: onExecute)
        else if (!mine && myVote == null && !approved)
          Row(children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: SpColors.negative),
                onPressed: busy ? null : () => onVote(false),
                child: const Text('Reject'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: busy ? null : () => onVote(true), child: const Text('Approve'))),
          ])
        else if (myVote != null)
          Text(myVote == 'APPROVE' ? 'You approved this' : 'You rejected this', style: const TextStyle(color: SpColors.inkMuted, fontSize: 12.5)),
        if (mine)
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: busy ? null : onCancel, child: const Text('Cancel request'))),
      ]),
    );
  }
}
