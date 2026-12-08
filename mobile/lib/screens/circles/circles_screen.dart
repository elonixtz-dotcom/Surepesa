import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../../widgets/feature_journey.dart';
import '../pay/pay_widgets.dart';
import 'circle_detail_screen.dart';

/// Circles ★ home: your circles, pending invitations, and the create flow.
/// Circles track goals and contributions — they never hold members' money.
class CirclesScreen extends StatefulWidget {
  const CirclesScreen({super.key});

  @override
  State<CirclesScreen> createState() => _CirclesScreenState();
}

class _CirclesScreenState extends State<CirclesScreen> {
  List<CircleSummary>? _circles;
  List<CircleInvitationView> _invitations = [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = AppScope.read(context).circles;
      final results = await Future.wait([api.list(), api.myInvitations()]);
      if (mounted) {
        setState(() {
          _circles = results[0] as List<CircleSummary>;
          _invitations = results[1] as List<CircleInvitationView>;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(CircleInvitationView inv, bool accept) async {
    try {
      final api = AppScope.read(context).circles;
      await (accept ? api.acceptInvitation(inv.token) : api.declineInvitation(inv.token));
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
        data: journeyTheme(context, circleEmerald, const Color(0xFF103C34)),
        child: Scaffold(
          appBar: AppBar(title: const Text('Circles')),
          extendBodyBehindAppBar: true,
          body: GradientBackground(
            child: SafeArea(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                  children: [
                    JourneyHero(
                        title: _circles?.isNotEmpty == true ? 'Together, we go further.' : 'Stronger together.',
                        subtitle: 'Connect with your people. Make everyday payments easier and work towards shared goals.',
                        icon: Icons.hub_outlined,
                        accent: circleEmerald,
                        dark: const Color(0xFF103C34),
                        eyebrow: 'SUREPESA / CIRCLES'),
                    const SizedBox(height: 16),
                    if (_invitations.isNotEmpty) ...[
                      const SectionHeader(title: 'Invitations'),
                      const SizedBox(height: 8),
                      for (final inv in _invitations)
                        SpCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(inv.circleName ?? 'A Circle', style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('Invited by ${inv.inviterName ?? 'a SurePesa user'}',
                                  style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => _answer(inv, false),
                                      child: const Text('Decline'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: FilledButton(
                                      onPressed: () => _answer(inv, true),
                                      child: const Text('Join'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),
                    ],
                    if (_error != null)
                      InfoNotice(tone: PillTone.negative, text: _error.toString())
                    else if (_circles == null)
                      const JourneyProgress(label: 'Loading your Circles…', accent: circleEmerald)
                    else if (_circles!.isEmpty)
                      SpCard(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        const Text('Build your foundation.', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        const Text('Start with family, friends or your community. Invite your people when you are ready.'),
                        const SizedBox(height: 16),
                        FilledButton(
                            onPressed: () => Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => const CreateCircleScreen()))
                                .then((_) => _load()),
                            child: const Text('Build your Circle')),
                      ]))
                    else
                      for (final c in _circles!) ...[
                        SpCard(
                          onTap: () => Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => CircleDetailScreen(circleId: c.id)))
                              .then((_) => _load()),
                          child: Row(
                            children: [
                              IconChip(
                                icon: switch (c.type) {
                                  'FAMILY' => Icons.family_restroom_rounded,
                                  'STUDENT' => Icons.school_rounded,
                                  'VIKOBA' => Icons.groups_rounded,
                                  'FRIENDS' => Icons.diversity_3_rounded,
                                  _ => Icons.circle_outlined,
                                },
                                background: SpColors.mint,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                    Text('${c.memberCount} members · ${c.myRole.toLowerCase()}',
                                        style: const TextStyle(color: SpColors.ink2, fontSize: 12.5)),
                                  ],
                                ),
                              ),
                              if (c.status != 'ACTIVE') const StatusPill(label: 'Archived', tone: PillTone.neutral),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
              ),
            ),
          ),
          floatingActionButton: _circles?.isEmpty == true
              ? null
              : FloatingActionButton.extended(
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreateCircleScreen())).then((_) => _load()),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New circle'),
                ),
        ));
  }
}

/// Creates a Circle on one of the templates (Family / Student / Vikoba / Friends / Custom).
class CreateCircleScreen extends StatefulWidget {
  const CreateCircleScreen({super.key});

  @override
  State<CreateCircleScreen> createState() => _CreateCircleScreenState();
}

class _CreateCircleScreenState extends State<CreateCircleScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _purpose = TextEditingController();
  final _target = TextEditingController();
  String _type = 'FAMILY';
  bool _busy = false;
  int _step = 0;
  void _next() {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    journeyFeedback();
    setState(() => _step++);
  }

  @override
  void dispose() {
    _name.dispose();
    _purpose.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate() || _name.text.trim().length < 2) return;
    setState(() => _busy = true);
    try {
      final circle = await AppScope.read(context).circles.create(
            name: _name.text.trim(),
            type: _type,
            purpose: _purpose.text.trim(),
            targetAmountMinor: _target.text.trim().isEmpty ? null : toMinorUnitsString(_target.text),
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => CircleDetailScreen(circleId: circle.id)),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const dark = Color(0xFF103C34);
    final reduced = MediaQuery.disableAnimationsOf(context);
    const labels = ['Foundation', 'Identity', 'Goals'];
    const types = {'FAMILY': 'Family', 'STUDENT': 'Students', 'VIKOBA': 'Vikoba', 'FRIENDS': 'Friends', 'CUSTOM': 'Custom'};
    return Theme(
        data: journeyTheme(context, circleEmerald, dark),
        child: Scaffold(
          appBar: AppBar(title: const Text('Build your Circle')),
          body: SafeArea(
              child: Column(children: [
            Expanded(
                child: ListView(padding: const EdgeInsets.all(20), children: [
              JourneySteps(step: _step, labels: labels, accent: circleEmerald),
              const SizedBox(height: 16),
              JourneyHero(
                  title: ['Build your foundation.', 'Connect with your people.', 'Achieve more together.'][_step],
                  subtitle: [
                    'Choose the community that matters to you.',
                    'Give your Circle an identity. You can invite your people after creation.',
                    'Set an optional target today, or add goals and plan contributions later.'
                  ][_step],
                  icon: [Icons.hub_outlined, Icons.people_outline_rounded, Icons.flag_outlined][_step],
                  accent: circleEmerald,
                  dark: dark,
                  eyebrow: 'SUREPESA / CIRCLES'),
              const SizedBox(height: 20),
              if (_busy) ...[
                const JourneyProgress(label: 'Creating your Circle…', accent: circleEmerald, icon: Icons.hub_outlined),
                const SizedBox(height: 12)
              ],
              Form(
                  key: _form,
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_step),
                    tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
                    duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
                    builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (_step == 0) ...[
                        for (final item in types.entries)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                    backgroundColor: _type == item.key ? SpColors.mint : Colors.white,
                                    foregroundColor: circleEmerald,
                                    padding: const EdgeInsets.all(16)),
                                onPressed: _busy
                                    ? null
                                    : () {
                                        journeyFeedback();
                                        setState(() => _type = item.key);
                                      },
                                child: Row(children: [
                                  Icon(_type == item.key ? Icons.radio_button_checked : Icons.radio_button_off),
                                  const SizedBox(width: 12),
                                  Expanded(child: Text(item.value))
                                ]),
                              )),
                      ] else if (_step == 1) ...[
                        TextFormField(
                            controller: _name,
                            enabled: !_busy,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(labelText: 'Circle name'),
                            validator: (v) => (v == null || v.trim().length < 2) ? 'Give your Circle a name' : null),
                        const SizedBox(height: 12),
                        TextFormField(
                            controller: _purpose,
                            enabled: !_busy,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _next(),
                            decoration: const InputDecoration(labelText: 'Purpose (optional)')),
                      ] else ...[
                        TextFormField(
                            controller: _target,
                            enabled: !_busy,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _submit(),
                            decoration: const InputDecoration(labelText: 'Overall target (TZS, optional)'),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) return null;
                              return toMinorUnitsString(v) == null ? 'Enter a valid amount' : null;
                            }),
                        const SizedBox(height: 12),
                        SpCard(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          DetailRow(label: 'Circle', value: _name.text),
                          DetailRow(label: 'Type', value: types[_type]!),
                          const SizedBox(height: 8),
                          const Text('Invite members and manage individual goals in your Circle workspace.'),
                        ])),
                      ],
                    ]),
                  )),
              // Right under the fields, not pinned to the screen's bottom edge: on some phones the
              // page stays taller than the screen after the keyboard closes, and a pinned button
              // ends up out of sight.
              const SizedBox(height: 24),
              Row(children: [
                if (_step > 0) ...[
                  // Buttons are full width in the theme, so each needs its share of the row.
                  Expanded(
                    child: OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () {
                                journeyFeedback();
                                setState(() => _step--);
                              },
                        child: const Text('Back')),
                  ),
                  const SizedBox(width: 10)
                ],
                Expanded(
                    flex: 2,
                    child: BusyButton(
                        label: _step == 2 ? 'Create my Circle' : 'Continue',
                        busy: _busy,
                        onPressed: _busy ? null : (_step == 2 ? _submit : _next))),
              ]),
            ])),
          ])),
        ));
  }
}
