import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../state/kyc_models.dart';
import '../widgets/common.dart';
import 'kyc/nida_screen.dart';
import 'kyc/selfie_screen.dart';
import 'verify_submit_screen.dart';

/// Identity verification hub: where the customer stands, what each level unlocks, and the
/// next step (NIDA number → selfie). Resumes a half-finished verification.
class VerifyScreen extends StatefulWidget {
  const VerifyScreen({super.key});

  @override
  State<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends State<VerifyScreen> {
  KycStatusView? _status;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await AppScope.read(context).kyc.status();
      if (mounted) setState(() => (_status = s, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    await AppScope.read(context).refresh().catchError((_) {});
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Verify your identity')),
      body: SafeArea(
        child: _error != null && s == null
            ? _Failed(onRetry: _load)
            : s == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(onRefresh: _load, child: _body(s)),
      ),
    );
  }

  Widget _body(KycStatusView s) {
    final tier = s.kycTier;
    final sub = s.submission;
    final nidaDone = sub?.checks['NIDA_LOOKUP'] == 'PASSED' || tier == 'TIER_2';
    final selfieDone = tier == 'TIER_2';

    final (headline, lead) = switch ((tier, s)) {
      ('TIER_2', _) => ('You are fully verified', 'NIDA and selfie checks passed. Your highest limits are active.'),
      (_, final v) when v.inReview => ('We are checking your details', 'A SurePesa officer is reviewing your verification, usually within one working day.'),
      (_, final v) when v.awaitingSelfie => ('One step left', 'Your NIDA number checks out. Take a quick selfie to finish.'),
      ('TIER_1', _) => ('Raise your limits', 'You are verified. Add a NIDA and selfie check to unlock higher limits.'),
      _ when s.kycStatus == 'REJECTED' => ('Let\'s try that again', sub?.rejectionReason ?? 'We could not verify your details. Check them and try again.'),
      _ => ('Verify in about 2 minutes', 'Tanzanian payment rules require us to confirm who you are. Have your NIDA number ready.'),
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        _TierBadge(tier: tier),
        const SizedBox(height: 14),
        Text(headline, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.6, height: 1.15)),
        const SizedBox(height: 8),
        Text(lead, style: const TextStyle(fontSize: 14.5, color: SpColors.ink2, height: 1.5)),
        const SizedBox(height: 20),
        _Progress(steps: [true, nidaDone, selfieDone]),
        const SizedBox(height: 16),
        const _Step(n: 1, title: 'Phone number', subtitle: 'Confirmed when you signed up', state: _StepState.done),
        const SizedBox(height: 10),
        _Step(
          n: 2,
          title: 'NIDA number',
          subtitle: nidaDone ? 'Matched with the national registry' : 'Your 20-digit number from the ID card',
          state: nidaDone ? _StepState.done : _StepState.next,
        ),
        const SizedBox(height: 10),
        _Step(
          n: 3,
          title: 'Selfie check',
          subtitle: selfieDone
              ? 'Liveness and face match passed'
              : s.inReview
                  ? 'In review by SurePesa'
                  : 'A live photo, matched to your NIDA photo',
          state: selfieDone ? _StepState.done : (nidaDone || s.awaitingSelfie ? _StepState.next : _StepState.todo),
        ),
        const SizedBox(height: 18),
        _Limits(status: s),
        const SizedBox(height: 18),
        const InfoNotice(
          icon: Icons.lock_outline_rounded,
          tone: PillTone.neutral,
          text: 'We check your number with NIDA and compare your selfie with your NIDA photo. '
              'We keep the selfie privately for compliance and never store a face template.',
        ),
        const SizedBox(height: 18),
        if (s.awaitingSelfie)
          FilledButton.icon(
            icon: const Icon(Icons.face_retouching_natural_rounded),
            onPressed: () => _open(SelfieScreen(submissionId: sub!.id, attemptsLeft: sub.selfieAttemptsLeft)),
            label: const Text('Take your selfie'),
          )
        else if (tier != 'TIER_2' && !s.inReview) ...[
          FilledButton.icon(
            icon: const Icon(Icons.badge_outlined),
            onPressed: () => _open(const NidaScreen()),
            label: Text(tier == 'TIER_1' ? 'Upgrade with NIDA' : 'Start with my NIDA number'),
          ),
          if (tier == 'TIER_0') ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _open(const KycSubmitScreen()),
              child: const Text('No NIDA number? Use a passport or other ID'),
            ),
          ],
        ],
      ],
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Could not load your verification', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
        ]),
      );
}

class _TierBadge extends StatelessWidget {
  const _TierBadge({required this.tier});

  final String tier;

  @override
  Widget build(BuildContext context) {
    final (label, tone, icon) = switch (tier) {
      'TIER_2' => ('Level 2 · Fully verified', PillTone.positive, Icons.verified_rounded),
      'TIER_1' => ('Level 1 · Verified', PillTone.info, Icons.verified_outlined),
      _ => ('Level 0 · Not verified', PillTone.warning, Icons.shield_outlined),
    };
    return Align(alignment: Alignment.centerLeft, child: StatusPill(label: label, tone: tone, icon: icon));
  }
}

/// Three-segment bar: phone, NIDA, selfie.
class _Progress extends StatelessWidget {
  const _Progress({required this.steps});

  final List<bool> steps;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < steps.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              curve: Curves.easeOutCubic,
              height: 6,
              decoration: BoxDecoration(
                color: steps[i] ? SpColors.teal : SpColors.border,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
        ],
      ]);
}

class _Limits extends StatelessWidget {
  const _Limits({required this.status});

  final KycStatusView status;

  @override
  Widget build(BuildContext context) {
    final verified = status.kycTier != 'TIER_0';
    return SpCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Your limits', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: SpColors.ink2)),
        const SizedBox(height: 10),
        if (!verified)
          const Text('You can receive money now. Verify to send, pay and withdraw.', style: TextStyle(fontSize: 14, height: 1.4))
        else ...[
          _LimitRow(label: 'Per payment', value: formatMinorUnits(status.perTransactionLimit, 'TZS')),
          _LimitRow(label: 'Per day', value: formatMinorUnits(status.dailyLimit, 'TZS')),
        ],
        if (status.kycTier != 'TIER_2') ...[
          const SizedBox(height: 8),
          const Text('Level 2 raises this to TZS 5,000,000 per payment and TZS 10,000,000 a day.',
              style: TextStyle(fontSize: 12.5, color: SpColors.inkMuted, height: 1.4)),
        ],
      ]),
    );
  }
}

class _LimitRow extends StatelessWidget {
  const _LimitRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14, color: SpColors.ink2))),
          Text(value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        ]),
      );
}

enum _StepState { done, next, todo }

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.title, required this.subtitle, required this.state});

  final int n;
  final String title;
  final String subtitle;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final marker = switch (state) {
      _StepState.done => Container(
          width: 32,
          height: 32,
          decoration: const BoxDecoration(color: SpColors.positive, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, color: Colors.white, size: 18),
        ),
      _ => Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: state == _StepState.next ? SpColors.teal : SpColors.border, width: 2),
          ),
          child: Text('$n',
              style: TextStyle(fontWeight: FontWeight.w800, color: state == _StepState.next ? SpColors.teal : SpColors.inkMuted)),
        ),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: SpColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: state == _StepState.next ? Border.all(color: SpColors.teal, width: 2) : null,
      ),
      child: Row(children: [
        marker,
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            Text(subtitle, style: const TextStyle(fontSize: 13, color: SpColors.inkMuted)),
          ]),
        ),
        Text(
          switch (state) { _StepState.done => 'Done', _StepState.next => 'Next', _StepState.todo => '' },
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: state == _StepState.done ? SpColors.positive : SpColors.teal),
        ),
      ]),
    );
  }
}
