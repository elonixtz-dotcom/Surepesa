import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../../widgets/feature_journey.dart';
import '../pushbill/create_pushbill_screen.dart';
import '../../state/payment_models.dart';
import '../pay/pay_form_screen.dart';
import 'goal_planner_screen.dart';
import 'funded_goal_screen.dart';
import 'exit_settlement_screen.dart';
import 'rotation_screen.dart';
import 'rotation_setup_screen.dart';
import '../../state/rotation_models.dart';
import '../../widgets/contacts_access.dart';

/// Circle dashboard with separate funded wallet balances and contribution records.
class CircleDetailScreen extends StatefulWidget {
  const CircleDetailScreen({super.key, required this.circleId});

  final String circleId;

  @override
  State<CircleDetailScreen> createState() => _CircleDetailScreenState();
}

class _CircleDetailScreenState extends State<CircleDetailScreen> {
  CircleDetail? _detail;
  CircleProgress? _progress;
  List<RotationSummary> _rotations = const [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = AppScope.read(context).circles;
      final results = await Future.wait([api.get(widget.circleId), api.progress(widget.circleId)]);
      if (mounted) {
        setState(() {
          _detail = results[0] as CircleDetail;
          _progress = results[1] as CircleProgress;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    if (!mounted) return;
    final circles = AppScope.read(context).circles;
    try {
      final rotations = await circles.rotations(widget.circleId);
      if (mounted) setState(() => _rotations = rotations);
    } catch (_) {
      // Rotations are optional on this screen; the rest still works without them.
    }
  }

  Future<void> _memberActions(CircleMemberView member, String circleName) async {
    if (member.userId == AppScope.read(context).me?.id) return;
    final phone = member.phone;
    final canSend = phone != null && isTzMobile(toE164(phone));
    final mode = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
              leading: InitialsAvatar(name: member.name ?? 'Member'),
              title: Text(member.name ?? 'Circle member'),
              subtitle: Text(circleName)),
          ListTile(
            leading: const Icon(Icons.send_rounded),
            title: const Text('Send Money'),
            subtitle: Text(canSend ? 'Transfer to this member’s SUREPESA wallet' : 'Member payment number unavailable'),
            enabled: canSend,
            onTap: canSend ? () => Navigator.pop(ctx, 'SEND') : null,
          ),
          ListTile(
              leading: const Icon(Icons.schedule_rounded),
              title: const Text('Standard PushBill'),
              subtitle: const Text('Request payment for later'),
              onTap: () => Navigator.pop(ctx, 'STANDARD')),
          ListTile(
              leading: const Icon(Icons.bolt_rounded),
              title: const Text('Live PushBill'),
              subtitle: const Text('Request payment now'),
              onTap: () => Navigator.pop(ctx, 'LIVE')),
        ],
      )),
    );
    if (!mounted || mode == null) return;
    if (mode == 'SEND') {
      if (!canSend) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            PayFormScreen(flow: PayFlow.send, initialRecipientPhone: phone, initialRecipientName: member.name ?? 'Circle member'),
      ));
    } else if (mode == 'STANDARD' || mode == 'LIVE') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CreatePushBillScreen(initialMode: mode, initialPayer: member, initialCircleName: circleName),
      ));
    }
    if (mounted) await _load();
  }

  Future<void> _openRotation(String id) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RotationScreen(rotationId: id)));
    if (mounted) await _load();
  }

  Future<void> _startRotation() async {
    final detail = _detail;
    if (detail == null) return;
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => RotationSetupScreen(circle: detail)));
    if (!mounted) return;
    await _load();
    if (id != null && mounted) await _openRotation(id);
  }

  Future<void> _invite() async {
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('Invite to this Circle', style: TextStyle(fontWeight: FontWeight.w800))),
          ListTile(
            leading: const Icon(Icons.contacts_rounded),
            title: const Text('Choose from contacts'),
            subtitle: const Text('Pick friends or family from your phone'),
            onTap: () => Navigator.pop(ctx, 'CONTACTS'),
          ),
          ListTile(
            leading: const Icon(Icons.dialpad_rounded),
            title: const Text('Type a number'),
            onTap: () => Navigator.pop(ctx, 'TYPE'),
          ),
        ]),
      ),
    );
    if (!mounted || how == null) return;
    if (how == 'CONTACTS') {
      final picked = await chooseFromContacts(context);
      if (picked == null || !mounted) return;
      try {
        await AppScope.read(context).circles.invite(widget.circleId, picked.phone);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Invited ${picked.name}'),
          persist: false,
          action: SnackBarAction(label: 'Add another', onPressed: _invite),
        ));
        _load();
      } catch (e) {
        if (mounted) showError(context, e);
      }
      return;
    }
    final phoneCtl = TextEditingController();
    final phone = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Invite a member'),
        content: TextField(
          controller: phoneCtl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Phone (+2557…)', hintText: '+255712345678'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, phoneCtl.text.trim()), child: const Text('Invite')),
        ],
      ),
    );
    if (!mounted || phone == null || phone.isEmpty) return;
    try {
      await AppScope.read(context).circles.invite(widget.circleId, phone);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invitation sent')));
        _load();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _addGoal() async {
    final detail = _detail;
    if (detail == null || !detail.summary.isOrganiser || detail.summary.status != 'ACTIVE') return;
    await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => GoalPlannerScreen(circle: detail),
    ));
    if (mounted) await _load();
  }

  Future<void> _contribute(CircleGoal? goal) async {
    if (goal?.isFunded == true) {
      showError(context, 'Funded goals require wallet authorization. Recording contributions here is disabled.');
      return;
    }
    final amount = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(goal == null ? 'Record a contribution' : 'Contribute to ${goal.title}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'Amount (${_detail?.summary.currencyCode ?? 'TZS'})'),
            ),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note or receipt ref (optional)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Record')),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    final minor = toMinorUnitsString(amount.text);
    if (minor == null) {
      showError(context, 'Enter a valid amount');
      return;
    }
    try {
      final verification = await AppScope.read(context).circles.contribute(
            widget.circleId,
            goalId: goal?.id,
            amountMinor: minor,
            note: note.text.trim(),
            externalRef: note.text.trim().isEmpty ? null : note.text.trim(),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(verification == 'PROVIDER_CONFIRMED' ? 'Contribution confirmed' : 'Recorded as self-reported (unverified)'),
        ));
        _load();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _leave() async {
    final completed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => ExitSettlementScreen(circleId: widget.circleId),
    ));
    if (!mounted) return;
    if (completed == true) {
      Navigator.of(context).pop();
    } else {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final progress = _progress;
    return Theme(
        data: journeyTheme(context, circleEmerald, const Color(0xFF103C34)),
        child: Scaffold(
          appBar: AppBar(
            title: Text(detail?.summary.name ?? 'Circle'),
            actions: [
              if (detail != null && detail.summary.myRole != 'OWNER')
                IconButton(icon: const Icon(Icons.logout_rounded), tooltip: 'Exit & settlement', onPressed: _leave),
            ],
          ),
          extendBodyBehindAppBar: true,
          body: GradientBackground(
            child: SafeArea(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
                  children: [
                    if (_error != null)
                      InfoNotice(tone: PillTone.negative, text: _error.toString())
                    else if (detail == null || progress == null)
                      const JourneyProgress(label: 'Opening your Circle…', accent: circleEmerald, icon: Icons.hub_outlined)
                    else ...[
                      JourneyHero(
                          title: detail.summary.name,
                          subtitle: detail.summary.purpose?.isNotEmpty == true
                              ? detail.summary.purpose!
                              : 'Connect with your people. Build goals together.',
                          icon: Icons.hub_outlined,
                          accent: circleEmerald,
                          dark: const Color(0xFF103C34),
                          eyebrow: 'SUREPESA / YOUR CIRCLE'),
                      const SizedBox(height: 12),
                      const SectionHeader(title: 'Members'),
                      const SizedBox(height: 10),
                      SizedBox(
                          height: 110,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: detail.members.length + (detail.summary.isOrganiser ? 1 : 0),
                            separatorBuilder: (_, __) => const SizedBox(width: 12),
                            itemBuilder: (context, index) {
                              if (index == detail.members.length) {
                                return SizedBox(
                                    width: 72,
                                    child: InkWell(
                                        onTap: _invite,
                                        child: const Column(children: [
                                          CircleAvatar(radius: 25, child: Icon(Icons.person_add_alt_1_rounded)),
                                          SizedBox(height: 8),
                                          Text('Invite')
                                        ])));
                              }
                              final m = detail.members[index];
                              final mine = m.userId == AppScope.read(context).me?.id;
                              final name = mine ? 'You' : m.name ?? 'Member';
                              return SizedBox(
                                  width: 76,
                                  child: InkWell(
                                    onTap: mine ? null : () => _memberActions(m, detail.summary.name),
                                    child: Column(children: [
                                      InitialsAvatar(name: name),
                                      const SizedBox(height: 8),
                                      Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                                      if (!mine) const Icon(Icons.bolt_rounded, size: 14)
                                    ]),
                                  ));
                            },
                          )),
                      const SizedBox(height: 8),
                      _RotationCard(
                        rotations: _rotations,
                        canStart: detail.summary.isOrganiser && detail.summary.status == 'ACTIVE',
                        currency: detail.summary.currencyCode,
                        onOpen: _openRotation,
                        onStart: _startRotation,
                      ),
                      const SizedBox(height: 12),
                      if (detail.summary.isOrganiser && detail.summary.status == 'ACTIVE')
                        OutlinedButton.icon(onPressed: _addGoal, icon: const Icon(Icons.flag_outlined), label: const Text('New goal')),
                      const SizedBox(height: 12),
                      SpCard(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Total funded goal balances', style: TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                            progress.fundedBalanceMinor == null
                                ? 'Balance unavailable'
                                : formatMinorUnits(progress.fundedBalanceMinor, progress.currencyCode),
                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                        const Text('Simulated funds across separate goal wallets, including any reserved funds.'),
                      ])),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: SpCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Confirmed records', style: TextStyle(color: SpColors.ink2, fontSize: 12)),
                                  Text(formatMinorUnits(progress.confirmedTotal, progress.currencyCode),
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SpCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Self-reported records', style: TextStyle(color: SpColors.ink2, fontSize: 12)),
                                  Text(formatMinorUnits(progress.unverifiedTotal, progress.currencyCode),
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const InfoNotice(
                          text:
                              'Contribution records show historical activity. They are not current wallet balances. Reserved goal funds are not freely spendable.'),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(child: SectionHeader(title: 'Goals')),
                          if (detail.summary.isOrganiser && detail.summary.status == 'ACTIVE')
                            TextButton.icon(onPressed: _addGoal, icon: const Icon(Icons.add_rounded), label: const Text('Goal')),
                        ],
                      ),
                      for (final goal in detail.goals.where((g) => g.isFunded)) ...[
                        Builder(builder: (context) {
                          final p = progress.goals.where((g) => g.goalId == goal.id).firstOrNull;
                          final balance = BigInt.tryParse(p?.walletBalanceMinor ?? '');
                          final target = BigInt.tryParse(goal.targetAmountMinor);
                          final ratio = balance != null && target != null && target > BigInt.zero
                              ? (balance.toDouble() / target.toDouble()).clamp(0.0, 1.0).toDouble()
                              : 0.0;
                          return SpCard(
                            onTap: () async {
                              await Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => FundedGoalScreen(goalId: goal.id),
                              ));
                              if (mounted) await _load();
                            },
                            child: Row(children: [
                              const Icon(Icons.savings_outlined),
                              const SizedBox(width: 12),
                              Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(goal.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                                Text('Funded goal · Target ${formatMinorUnits(goal.targetAmountMinor, progress.currencyCode)}'),
                                Text(
                                    balance == null
                                        ? 'Wallet balance unavailable'
                                        : 'Current balance: ${formatMinorUnits(p?.walletBalanceMinor, progress.currencyCode)}',
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                                if (balance != null) ...[const SizedBox(height: 8), LinearProgressIndicator(value: ratio)],
                                const Text('Open goal for withdrawal and reservation details'),
                              ])),
                              const Icon(Icons.chevron_right_rounded),
                            ]),
                          );
                        }),
                        const SizedBox(height: 10),
                      ],
                      if (detail.goals.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('No goals yet', style: TextStyle(color: SpColors.ink2)),
                        )
                      else
                        for (final g in progress.goals.where((g) => detail.goals.any((d) => d.id == g.goalId && !d.isFunded))) ...[
                          SpCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(child: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w700))),
                                    if (g.status == 'ACHIEVED') const StatusPill(label: 'Achieved', tone: PillTone.positive),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                    value: g.ratio.clamp(0.0, 1.0), minHeight: 8, borderRadius: BorderRadius.circular(4)),
                                const SizedBox(height: 8),
                                Text(
                                  '${formatMinorUnits(g.confirmed, progress.currencyCode)} confirmed of ${formatMinorUnits(g.target, progress.currencyCode)}'
                                  '${BigInt.parse(g.unverified) > BigInt.zero ? ' · +${formatMinorUnits(g.unverified, progress.currencyCode)} self-reported' : ''}',
                                  style: const TextStyle(color: SpColors.ink2, fontSize: 12.5),
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    onPressed: () => _contribute(detail.goals.firstWhere((d) => d.id == g.goalId)),
                                    icon: const Icon(Icons.add_circle_outline_rounded),
                                    label: const Text('Contribute'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(child: SectionHeader(title: 'Member contribution records')),
                          if (detail.summary.isOrganiser && detail.summary.status == 'ACTIVE')
                            TextButton.icon(
                                onPressed: _invite, icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Invite')),
                        ],
                      ),
                      for (final m in detail.members)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(m.name ?? 'Circle member', style: const TextStyle(fontSize: 13)),
                          subtitle: Text(m.role.toLowerCase(), style: const TextStyle(fontSize: 11)),
                          leading: InitialsAvatar(name: m.name ?? 'Member'),
                          onTap: () => _memberActions(m, detail.summary.name),
                          trailing: Text(formatMinorUnits(
                              progress.members.where((p) => p.userId == m.userId).firstOrNull?.confirmed, progress.currencyCode)),
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => _contribute(null),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Record a contribution'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ));
  }
}

/// Rotating savings (vikoba) on the Circle screen: the open rotation at a glance, or a way to start one.
class _RotationCard extends StatelessWidget {
  const _RotationCard({
    required this.rotations,
    required this.canStart,
    required this.currency,
    required this.onOpen,
    required this.onStart,
  });

  final List<RotationSummary> rotations;
  final bool canStart;
  final String currency;
  final void Function(String id) onOpen;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final open = rotations.where((r) => r.isOpen).firstOrNull;
    final past = rotations.where((r) => !r.isOpen && r.status == 'COMPLETED').toList();
    if (open == null && !canStart && past.isEmpty) return const SizedBox.shrink();
    Widget icon() => Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(gradient: SpColors.brandGradient, borderRadius: BorderRadius.circular(SpRadii.control)),
          child: const Icon(Icons.autorenew_rounded, color: Colors.white),
        );
    if (open != null) {
      final per = open.frequency == 'WEEKLY' ? 'week' : 'month';
      return SpCard(
        onTap: () => onOpen(open.id),
        child: Row(children: [
          icon(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Rotating savings', style: TextStyle(fontWeight: FontWeight.w800)),
              Text(
                open.status == 'ACTIVE'
                    ? 'Round ${open.currentRound} of ${open.members} · ${formatMinorUnits(open.heldMinor, currency)} in the pot'
                    : 'Waiting for members to agree',
                style: const TextStyle(color: SpColors.ink2, fontSize: 13),
              ),
              Text('${formatMinorUnits(open.contributionMinor, currency)} each $per · pay no. ${open.payNumber}',
                  style: const TextStyle(color: SpColors.inkMuted, fontSize: 12)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded),
        ]),
      );
    }
    return SpCard(
      onTap: canStart ? onStart : (past.isEmpty ? null : () => onOpen(past.first.id)),
      child: Row(children: [
        icon(),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(canStart ? 'Start rotating savings' : 'Last rotation', style: const TextStyle(fontWeight: FontWeight.w800)),
            Text(
              canStart
                  ? 'Vikoba: everyone pays in each round, one member takes the pot, in turns.'
                  : 'Completed. Every member received their turn.',
              style: const TextStyle(color: SpColors.ink2, fontSize: 13),
            ),
          ]),
        ),
        Icon(canStart ? Icons.add_circle_outline_rounded : Icons.chevron_right_rounded, color: SpColors.teal),
      ]),
    );
  }
}
