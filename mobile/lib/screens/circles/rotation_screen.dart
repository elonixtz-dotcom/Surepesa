import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/funds.dart';
import '../../state/rotation_models.dart';
import '../../widgets/common.dart';
import '../pay/pin_sheet.dart';

/// One rotating-savings pot (vikoba): whose turn it is, how much is in, who has paid and who
/// still owes, the pot's pay number, and every past round with its payments.
class RotationScreen extends StatefulWidget {
  const RotationScreen({super.key, required this.rotationId});

  final String rotationId;

  @override
  State<RotationScreen> createState() => _RotationScreenState();
}

class _RotationScreenState extends State<RotationScreen> {
  RotationDetail? _r;
  Object? _error;
  bool _busy = false;
  String? _pendingKey;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).circles.rotation(widget.rotationId);
      if (mounted) {
        setState(() {
          _r = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String _money(String minor) => formatMinorUnits(minor, _r?.currencyCode ?? 'TZS');

  String _nameOf(String userId, String? name) => userId == AppScope.read(context).me?.id ? 'You' : name ?? 'Member';

  Future<void> _accept() async {
    setState(() => _busy = true);
    try {
      await AppScope.read(context).circles.acceptRotation(widget.rotationId);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this rotation?'),
        content: const Text('No money has been collected yet. You can set up a new one afterwards.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel rotation')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.read(context).circles.cancelRotation(widget.rotationId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _remind() async {
    setState(() => _busy = true);
    try {
      final result = await AppScope.read(context).circles.remindRotation(widget.rotationId);
      final n = result['reminded'] as int? ?? 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reminded $n ${n == 1 ? 'member' : 'members'}.')));
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The organiser's nudge, once a day: who it goes to depends on whether the rotation has started.
  Widget _remindButton(RotationDetail r, int waiting) {
    final me = AppScope.read(context).me?.id;
    if (r.createdById != me || waiting == 0) return const SizedBox.shrink();
    final again = r.remindAgainAt;
    return OutlinedButton.icon(
      onPressed: _busy || again != null ? null : _remind,
      icon: const Icon(Icons.notifications_active_outlined),
      label: Text(again != null
          ? 'Reminded · again ${shortDate(again)} ${again.hour.toString().padLeft(2, '0')}:${again.minute.toString().padLeft(2, '0')}'
          : 'Remind ${waiting == 1 ? 'them' : 'all $waiting'}'),
    );
  }

  Future<void> _pay() async {
    final r = _r!;
    final round = r.current!;
    final app = AppScope.read(context);
    // The balance rule: nothing proceeds without enough in the wallet.
    final short = shortfallMessage(app.me?.walletIn(r.currencyCode), decimalOf(BigInt.parse(r.contributionMinor)));
    if (short != null) {
      showError(context, short);
      return;
    }
    final key = _pendingKey ??= newIdempotencyKey();
    final result = await showPinSheet<Map<String, dynamic>>(
      context,
      summary: 'Pay ${_money(r.contributionMinor)} into ${r.circleName} for round ${round.number}. '
          'It goes to ${_nameOf(round.recipientUserId, round.recipientName)} once everyone has paid.',
      submit: (pin) => app.circles.payRotation(r.id, pin: pin, idempotencyKey: key),
    );
    if (!mounted || result == null) return;
    _pendingKey = null;
    await app.paymentMade();
    final payout = result['payout'] as Map<String, dynamic>?;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(payout == null
            ? 'Paid. Waiting for ${round.outstanding.length - 1} more.'
            : 'You completed the round. ${_money(payout['amountMinor'] as String)} went to '
                '${_nameOf(round.recipientUserId, round.recipientName)}.'),
      ));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: Text(r?.circleName ?? 'Rotation')),
      body: GradientBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
              children: [
                if (_error != null)
                  InfoNotice(tone: PillTone.negative, text: _error.toString())
                else if (r == null)
                  const Padding(padding: EdgeInsets.only(top: 120), child: Center(child: CircularProgressIndicator()))
                else ...[
                  _Heading(r: r),
                  const SizedBox(height: 16),
                  _Wheel(r: r, nameOf: _nameOf, money: _money),
                  const SizedBox(height: 16),
                  if (r.isPending) ..._pending(r) else if (r.isActive) ..._active(r) else _Done(r: r, money: _money),
                  const SizedBox(height: 12),
                  _PayNumber(payNumber: r.payNumber),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Payout order'),
                  const SizedBox(height: 8),
                  for (final (i, round) in r.rounds.indexed) _RoundTile(index: i, round: round, r: r, nameOf: _nameOf, money: _money),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _pending(RotationDetail r) {
    final waiting = r.order.where((m) => !m.accepted).toList();
    final me = AppScope.read(context).me?.id;
    return [
      InfoNotice(
        icon: Icons.how_to_reg_rounded,
        tone: PillTone.warning,
        text: 'Starts when everyone has agreed. Waiting for ${waiting.length}: '
            '${waiting.map((m) => _nameOf(m.userId, m.name)).join(', ')}.'
            '${r.acceptBy == null ? '' : ' If not everyone agrees by ${shortDate(r.acceptBy!)}, it is called off and nothing is collected.'}',
      ),
      const SizedBox(height: 12),
      _remindButton(r, waiting.where((m) => m.userId != me).length),
      if (r.amIn && !r.iAccepted)
        FilledButton.icon(
          onPressed: _busy ? null : _accept,
          icon: const Icon(Icons.check_rounded),
          label: Text('I agree: ${_money(r.contributionMinor)} ${r.frequency == 'WEEKLY' ? 'every week' : 'every month'}'),
        ),
      if (r.createdById == me) TextButton(onPressed: _cancel, child: const Text('Cancel rotation')),
    ];
  }

  List<Widget> _active(RotationDetail r) {
    final round = r.current!;
    final late = round.outstanding.where((o) => o.late).length;
    return [
      if (late > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InfoNotice(
            tone: PillTone.negative,
            icon: Icons.schedule_rounded,
            text: '$late ${late == 1 ? 'member is' : 'members are'} past the due date for round ${round.number}.',
          ),
        ),
      SpCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('This round', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Text('Due ${shortDate(round.dueDate)}', style: const TextStyle(color: SpColors.inkMuted)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in round.payments)
              _PersonChip(name: _nameOf(p.userId, p.name), tone: PillTone.positive, icon: Icons.check_circle_rounded),
            for (final o in round.outstanding)
              _PersonChip(
                name: _nameOf(o.userId, o.name),
                tone: o.late ? PillTone.negative : PillTone.neutral,
                icon: o.late ? Icons.error_outline_rounded : Icons.hourglass_empty_rounded,
              ),
          ]),
        ]),
      ),
      const SizedBox(height: 12),
      if (r.amIn && !r.iPaidThisRound)
        FilledButton.icon(
          onPressed: _pay,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          icon: const Icon(Icons.savings_rounded),
          label: Text('Pay ${_money(r.contributionMinor)} for round ${round.number}'),
        )
      else if (r.iPaidThisRound)
        const InfoNotice(tone: PillTone.positive, icon: Icons.check_circle_rounded, text: 'You have paid this round.'),
      const SizedBox(height: 8),
      _remindButton(r, round.outstanding.where((o) => o.userId != AppScope.read(context).me?.id).length),
    ];
  }
}

String shortDate(DateTime d) =>
    '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';

class _Heading extends StatelessWidget {
  const _Heading({required this.r});

  final RotationDetail r;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (r.status) {
      'ACTIVE' => ('Round ${r.currentRound} of ${r.rounds.length}', PillTone.info),
      'PENDING_ACCEPTANCE' => ('Waiting to start', PillTone.warning),
      'COMPLETED' => ('Completed', PillTone.positive),
      _ => ('Cancelled', PillTone.neutral),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Rotating savings', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SpColors.ink)),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: Text(
            '${r.order.length} members · ${r.frequency == 'WEEKLY' ? 'weekly' : 'monthly'}',
            style: const TextStyle(color: SpColors.inkMuted, fontSize: 13),
          ),
        ),
        StatusPill(label: label, tone: tone),
      ]),
    ]);
  }
}

/// The members around a ring, in payout order. The arc fills as this round's payments come in;
/// the member whose turn it is glows, members who have paid carry a tick.
class _Wheel extends StatelessWidget {
  const _Wheel({required this.r, required this.nameOf, required this.money});

  final RotationDetail r;
  final String Function(String userId, String? name) nameOf;
  final String Function(String minor) money;

  @override
  Widget build(BuildContext context) {
    final round = r.current;
    final paid = {for (final p in round?.payments ?? const <RotationPayment>[]) p.userId};
    final received = {
      for (final x in r.rounds)
        if (x.status == 'PAID_OUT') x.recipientUserId
    };
    final share = r.isCompleted ? 1.0 : BigInt.parse(round?.collectedMinor ?? '0') / BigInt.parse(r.potMinor);
    final still = MediaQuery.disableAnimationsOf(context);
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(builder: (context, c) {
        final size = c.maxWidth;
        final radius = size / 2 - 34;
        final n = r.order.length;
        return Stack(children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: share),
              duration: still ? Duration.zero : const Duration(milliseconds: 900),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => CustomPaint(painter: _RingPainter(progress: v, radius: radius)),
            ),
          ),
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(r.isCompleted ? 'Everyone received' : 'Pot this round', style: const TextStyle(color: SpColors.inkMuted, fontSize: 12)),
              const SizedBox(height: 2),
              FittedBox(
                child: Text(money(r.potMinor),
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -.5)),
              ),
              if (round != null && r.isActive) ...[
                const SizedBox(height: 4),
                Text('${money(round.collectedMinor)} in', style: const TextStyle(color: SpColors.teal, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text('goes to ${nameOf(round.recipientUserId, round.recipientName)}',
                    style: const TextStyle(color: SpColors.ink2, fontSize: 13)),
              ],
            ]),
          ),
          for (final (i, m) in r.order.indexed)
            _placed(
              size: size,
              radius: radius,
              angle: -math.pi / 2 + 2 * math.pi * i / n,
              child: _Seat(
                name: nameOf(m.userId, m.name),
                position: m.position,
                turn: r.isActive && round?.recipientUserId == m.userId,
                paid: r.isActive && paid.contains(m.userId),
                received: received.contains(m.userId),
                accepted: m.accepted,
                pending: r.isPending,
              ),
            ),
        ]);
      }),
    );
  }

  Widget _placed({required double size, required double radius, required double angle, required Widget child}) {
    const seat = 64.0;
    return Positioned(
      left: size / 2 + radius * math.cos(angle) - seat / 2,
      top: size / 2 + radius * math.sin(angle) - seat / 2,
      width: seat,
      height: seat + 18,
      child: child,
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.radius});

  final double progress;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: c, radius: radius);
    canvas.drawCircle(
        c,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..color = SpColors.mint);
    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * progress.clamp(0, 1),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round
        ..shader = const SweepGradient(
          startAngle: -math.pi / 2,
          endAngle: 3 * math.pi / 2,
          colors: [Color(0xFFE03A1E), Color(0xFFF57C12), Color(0xFFE03A1E)],
          transform: GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.radius != radius;
}

class _Seat extends StatelessWidget {
  const _Seat({
    required this.name,
    required this.position,
    required this.turn,
    required this.paid,
    required this.received,
    required this.accepted,
    required this.pending,
  });

  final String name;
  final int position;
  final bool turn;
  final bool paid;
  final bool received;
  final bool accepted;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final badge = pending
        ? (accepted ? Icons.check_rounded : Icons.more_horiz_rounded)
        : paid
            ? Icons.check_rounded
            : null;
    final badgeColor = pending ? (accepted ? SpColors.positive : SpColors.inkMuted) : SpColors.positive;
    return Semantics(
      label: '$position. $name${turn ? ', receives this round' : ''}${paid ? ', paid' : ''}${received ? ', already received' : ''}',
      excludeSemantics: true,
      child: Column(children: [
        Stack(clipBehavior: Clip.none, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              // Matches the avatar's rounded square.
              borderRadius: BorderRadius.circular(50 * 0.32),
              gradient: turn ? SpColors.brandGradient : null,
              color: turn ? null : Colors.white,
              boxShadow: [
                BoxShadow(
                  color: turn ? const Color(0x66F57C12) : const Color(0x14000000),
                  blurRadius: turn ? 18 : 8,
                  spreadRadius: turn ? 2 : 0,
                ),
              ],
            ),
            child: Opacity(opacity: received && !turn ? .55 : 1, child: InitialsAvatar(name: name, size: 44)),
          ),
          Positioned(
            left: -2,
            top: -2,
            child: Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: SpColors.ink, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
              child: Text('$position', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
            ),
          ),
          if (badge != null)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                child: Icon(badge, size: 12, color: Colors.white),
              ),
            ),
        ]),
        const SizedBox(height: 4),
        Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: turn ? FontWeight.w800 : FontWeight.w600, color: SpColors.ink)),
      ]),
    );
  }
}

class _PersonChip extends StatelessWidget {
  const _PersonChip({required this.name, required this.tone, required this.icon});

  final String name;
  final PillTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) => StatusPill(label: name, tone: tone, icon: icon);
}

/// The pot's own number: what members pay into, like a Lipa Namba.
class _PayNumber extends StatelessWidget {
  const _PayNumber({required this.payNumber});

  final String payNumber;

  @override
  Widget build(BuildContext context) {
    final spaced = '${payNumber.substring(0, 4)} ${payNumber.substring(4)}';
    return SpCard(
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(gradient: SpColors.brandGradient, borderRadius: BorderRadius.circular(SpRadii.control)),
          child: const Icon(Icons.tag_rounded, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Circle pay number', style: TextStyle(color: SpColors.inkMuted, fontSize: 12)),
            Text(spaced, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 1.5, color: SpColors.ink)),
            const Text('Only for this Circle’s members. Money here goes out only to whoever’s turn it is.',
                style: TextStyle(color: SpColors.inkMuted, fontSize: 11)),
          ]),
        ),
        IconButton(
          tooltip: 'Copy pay number',
          icon: const Icon(Icons.copy_rounded),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: payNumber));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pay number copied')));
          },
        ),
      ]),
    );
  }
}

class _Done extends StatelessWidget {
  const _Done({required this.r, required this.money});

  final RotationDetail r;
  final String Function(String minor) money;

  @override
  Widget build(BuildContext context) => InfoNotice(
        tone: r.isCompleted ? PillTone.positive : PillTone.neutral,
        icon: r.isCompleted ? Icons.celebration_rounded : Icons.block_rounded,
        text: r.isCompleted
            ? 'Every member received ${money(r.potMinor)}. The pot is empty, and you can start a new rotation.'
            : 'This rotation was cancelled before it started. No money was collected.',
      );
}

/// One round in the history: who it paid, when, and each member's payment with its receipt.
class _RoundTile extends StatelessWidget {
  const _RoundTile({required this.index, required this.round, required this.r, required this.nameOf, required this.money});

  final int index;
  final RotationRound round;
  final RotationDetail r;
  final String Function(String userId, String? name) nameOf;
  final String Function(String minor) money;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (round.status) {
      'PAID_OUT' => ('Paid out', PillTone.positive),
      'COLLECTING' => ('Collecting', PillTone.info),
      _ => ('Upcoming', PillTone.neutral),
    };
    final recipient = nameOf(round.recipientUserId, round.recipientName);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SpCard(
        padding: EdgeInsets.zero,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: round.status == 'COLLECTING',
            tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: round.status == 'COLLECTING' ? SpColors.teal : SpColors.mint,
              child: Text('${round.number}',
                  style: TextStyle(fontWeight: FontWeight.w800, color: round.status == 'COLLECTING' ? Colors.white : SpColors.teal)),
            ),
            title: Text(recipient, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(round.status == 'PAID_OUT' && round.paidOutAt != null
                ? 'Received ${money(r.potMinor)} · ${formatDateTime(round.paidOutAt!.toLocal())}'
                : 'Due ${shortDate(round.dueDate)} · ${money(round.collectedMinor)} of ${money(r.potMinor)}'),
            trailing: StatusPill(label: label, tone: tone),
            children: [
              if (round.payments.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Align(alignment: Alignment.centerLeft, child: Text('No payments yet', style: TextStyle(color: SpColors.inkMuted))),
                ),
              for (final p in round.payments)
                ListTile(
                  dense: true,
                  leading: InitialsAvatar(name: nameOf(p.userId, p.name), size: 32),
                  title: Text('${nameOf(p.userId, p.name)} paid ${money(p.amountMinor)}'),
                  subtitle: Text('SurePesa wallet · ${formatDateTime(p.paidAt.toLocal())} · ${p.reference}'),
                ),
              if (round.payoutReference != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.call_made_rounded, color: SpColors.positive),
                  title: Text('Pot paid to $recipient automatically'),
                  subtitle: Text(round.payoutReference!),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
