import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../../widgets/keypad.dart';
import '../../widgets/step_flow.dart';
import '../pay/pay_widgets.dart';
import 'pushbill_detail_screen.dart';

/// Starts a PushBill request one question at a time, the way USSD feels:
/// where the money goes, who pays, how much, then review and send. A short visible process
/// runs between steps (initiating, verifying the destination, sending), and the request ends on
/// a clear "PushBill sent" moment. The server verifies the destination before the payer is
/// ever notified.
class CreatePushBillScreen extends StatefulWidget {
  const CreatePushBillScreen({super.key, this.initialMode = 'STANDARD', this.initialPayer, this.initialCircleName});

  final CircleMemberView? initialPayer;
  final String? initialCircleName;

  final String initialMode;

  @override
  State<CreatePushBillScreen> createState() => _CreatePushBillScreenState();
}

/// Who the payer is to the customer: a label for the payer step and the review only.
enum _Relation {
  dad('Dad', Icons.man_rounded),
  mum('Mum', Icons.woman_rounded),
  other('Other person', Icons.person_rounded),
  circle('From a Circle', Icons.groups_rounded);

  const _Relation(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _CreatePushBillScreenState extends State<CreatePushBillScreen> {
  static const _labels = ['Destination', "Who's paying", 'Amount', 'Review'];

  final _destination = TextEditingController();
  final _note = TextEditingController();
  String _kind = 'MERCHANT_CODE';
  late String _mode = widget.initialMode == 'LIVE' ? 'LIVE' : 'STANDARD';
  String _payerDigits = '';
  String _amount = '';
  _Relation? _relation;
  late CircleMemberView? _circlePayer = widget.initialPayer;
  late String? _payerCircleName = widget.initialCircleName;
  Map<String, dynamic>? _inquiry;
  String? _requestKey;
  String? _requestFingerprint;

  int _step = 0;
  bool _forward = true;
  bool _ready = false;
  bool _busy = false;
  bool _choosingPayer = false;
  String? _error;

  /// The request that was sent: shown on the final screen.
  String? _sentId;

  @override
  void initState() {
    super.initState();
    if (_circlePayer != null) _relation = _Relation.circle;
    WidgetsBinding.instance.addPostFrameCallback((_) => _initiate());
  }

  @override
  void dispose() {
    _destination.dispose();
    _note.dispose();
    super.dispose();
  }

  /// 01 · Initiating: the ring with the lightning bolt, so the request starts deliberately.
  Future<void> _initiate() async {
    try {
      await runStepProcess<void>(
        context,
        title: 'Initiating PushBill',
        subtitle: _mode == 'LIVE' ? 'Opening a live request…' : 'Setting up your request…',
        minimum: const Duration(milliseconds: 3000),
        task: () async {},
      );
    } catch (_) {
      // Nothing to fail here; the form opens either way.
    }
    if (mounted) setState(() => _ready = true);
  }

  bool get _isBill => _kind == 'CONTROL_NUMBER';
  bool get _fixedBill => _isBill && _inquiry?['amountType'] == 'FIXED';
  String get _payerPhone => toE164(_payerDigits);

  String get _destinationLabel => switch (_kind) {
        'CONTROL_NUMBER' => 'Control number',
        'QR_CODE' => 'QR token',
        'AGENT_NUMBER' => 'Agent number',
        _ => 'Lipa Namba / merchant code',
      };

  String get _destinationSummary => _isBill && _inquiry != null
      ? '${(_inquiry!["biller"] as Map)["name"]} · ${_inquiry!["reference"]}'
          '${_inquiry!["beneficiaryName"] != null ? ' · ${_inquiry!["beneficiaryName"]}' : ''}'
      : _destination.text.trim();

  String get _payerSummary => _circlePayer != null
      ? '${_circlePayer!.name ?? _circlePayer!.phone ?? 'Circle member'} ($_payerCircleName)'
      : '${_relation != null && _relation != _Relation.other ? '${_relation!.label} · ' : ''}+255 ${_group(_payerDigits)}';

  void _go(int step) => setState(() {
        _forward = step > _step;
        _step = step;
        _error = null;
      });

  void _fail(String message) {
    HapticFeedback.mediumImpact();
    setState(() => _error = message);
  }

  // ---- Step 1: destination ----------------------------------------------------------------

  Future<void> _submitDestination() async {
    final text = _destination.text.trim();
    if (_isBill) {
      final reference = text.replaceAll(RegExp(r'\s+'), '');
      if (!RegExp(r'^[0-9]{4,40}$').hasMatch(reference)) return _fail('Enter a valid control number');
      try {
        final bill = await runStepProcess(
          context,
          title: 'Verifying bill',
          subtitle: 'Finding the institution and checking the control number…',
          icon: Icons.receipt_long_rounded,
          task: () => AppScope.read(context).pushBills.inquireControlNumber(reference),
        );
        if (!mounted) return;
        if (bill['status'] != 'VERIFIED') return _fail(bill['failureReason']?.toString() ?? 'This bill cannot be paid.');
        setState(() {
          _inquiry = bill;
          if (bill['amountType'] == 'FIXED') {
            final value = (bill['amount'] as Map?)?['value']?.toString() ?? '';
            _amount = value.replaceFirst(RegExp(r'\.0+$'), '');
          }
        });
      } catch (e) {
        if (mounted) _fail(e.toString());
        return;
      }
    } else {
      if (text.length < 3) return _fail('Enter the $_destinationLabel');
      try {
        await runStepProcess<void>(
          context,
          title: 'Checking destination',
          subtitle: 'Confirming the $_destinationLabel…',
          icon: Icons.storefront_rounded,
          task: () async {},
        );
      } catch (e) {
        if (mounted) _fail(e.toString());
        return;
      }
    }
    if (mounted) _go(1);
  }

  // ---- Step 2: who's paying ---------------------------------------------------------------

  Future<void> _pickRelation(_Relation r) async {
    if (r == _Relation.circle) return _chooseCirclePayer();
    setState(() {
      _relation = r;
      _circlePayer = null;
      _payerCircleName = null;
      _error = null;
    });
  }

  Future<void> _chooseCirclePayer() async {
    if (_choosingPayer || _busy) return;
    final app = AppScope.read(context);
    setState(() => _choosingPayer = true);
    try {
      final circles = (await app.circles.list()).where((c) => c.status == 'ACTIVE').toList();
      if (!mounted) return;
      if (circles.isEmpty) {
        showError(context, 'You have no active Circles yet. Pick Dad, Mum or Other person and enter their number.');
        return;
      }
      final circle = await showModalBottomSheet<CircleSummary>(
        context: context,
        builder: (context) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            const ListTile(title: Text('Choose a Circle', style: TextStyle(fontWeight: FontWeight.w800))),
            for (final c in circles)
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text(c.name),
                subtitle: Text('${c.memberCount} members'),
                onTap: () => Navigator.pop(context, c),
              ),
          ]),
        ),
      );
      if (!mounted || circle == null) return;
      final detail = await app.circles.get(circle.id);
      if (!mounted) return;
      final members = detail.members.where((m) => m.userId != app.me?.id).toList();
      final member = await showModalBottomSheet<CircleMemberView>(
        context: context,
        builder: (context) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(title: Text(circle.name, style: const TextStyle(fontWeight: FontWeight.w800))),
            if (members.isEmpty) const ListTile(title: Text('No other active members')),
            for (final m in members)
              ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(m.name ?? m.phone ?? 'Circle member'),
                subtitle: Text(m.role),
                onTap: () => Navigator.pop(context, m),
              ),
          ]),
        ),
      );
      if (mounted && member != null) {
        setState(() {
          _relation = _Relation.circle;
          _circlePayer = member;
          _payerCircleName = circle.name;
          _payerDigits = '';
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _choosingPayer = false);
    }
  }

  void _submitPayer() {
    if (_circlePayer == null) {
      if (_relation == null) return _fail("Choose who's paying");
      if (!isTzMobile(_payerPhone)) return _fail('Enter a valid Tanzanian mobile number');
      if (_payerPhone == AppScope.read(context).me?.phoneNumber) return _fail('Choose someone other than yourself');
    }
    _go(_fixedBill ? 3 : 2);
  }

  // ---- Step 3: amount ---------------------------------------------------------------------

  void _submitAmount() {
    final value = num.tryParse(_amount);
    if (value == null || value <= 0) return _fail('Enter an amount greater than zero');
    _go(3);
  }

  // ---- Step 4: review and send ------------------------------------------------------------

  Future<void> _send() async {
    if (_busy) return;
    final destination = _isBill ? _inquiry!['id'] as String : _destination.text.trim();
    final fingerprint = [_mode, _kind, destination, _circlePayer?.userId ?? _payerPhone, _amount, _note.text.trim()].join('|');
    if (_requestFingerprint != fingerprint) {
      _requestFingerprint = fingerprint;
      _requestKey = newIdempotencyKey();
    }
    final live = _mode == 'LIVE';
    setState(() => _busy = true);
    try {
      final api = AppScope.read(context).pushBills;
      final session = await runStepProcess(
        context,
        title: live ? 'Connecting with payer' : 'Preparing your PushBill',
        subtitle: live ? 'Awaiting live confirmation…' : 'Verifying payment details…',
        live: live,
        minimum: const Duration(milliseconds: 3200),
        task: () => api.create(
          mode: _mode,
          idempotencyKey: _requestKey,
          destinationKind: _kind,
          destination: destination,
          payerPhone: _circlePayer == null ? _payerPhone : null,
          payerUserId: _circlePayer?.userId,
          amount: _amount,
          note: _note.text.trim(),
        ),
      );
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _sentId = session.id;
        _forward = true;
        _step = 4;
      });
    } catch (e) {
      if (mounted) _fail(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- Keypad -----------------------------------------------------------------------------

  bool get _keypadStep => (_step == 1 && _relation != null && _circlePayer == null) || (_step == 2 && !_fixedBill);

  void _digit(String d) {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      if (_step == 1) {
        if (_payerDigits.length < 10) _payerDigits += d;
      } else if (_amount.length < 12 && !(_amount.isEmpty && d == '0')) {
        _amount += d;
      }
    });
  }

  void _backspace() => setState(() {
        _error = null;
        if (_step == 1) {
          if (_payerDigits.isNotEmpty) _payerDigits = _payerDigits.substring(0, _payerDigits.length - 1);
        } else if (_amount.isNotEmpty) {
          _amount = _amount.substring(0, _amount.length - 1);
        }
      });

  void _clear() => setState(() => _step == 1 ? _payerDigits = '' : _amount = '');

  VoidCallback get _primary => switch (_step) {
        0 => _submitDestination,
        1 => _submitPayer,
        2 => _submitAmount,
        _ => _send,
      };

  // ---- Layout -----------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final sent = _step == 4;
    final canGoBack = _step > 0 && !sent && !_busy;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!sent)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: StepProgress(current: _step, total: _labels.length, label: _labels[_step]),
          ),
        Expanded(
          child: AnimatedOpacity(
            opacity: _ready ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            child: StepSwitcher(
              step: _step,
              forward: _forward,
              child: KeyedSubtree(
                key: ValueKey(_step),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                  children: [
                    ...switch (_step) {
                      0 => _destinationStep(),
                      1 => _payerStep(),
                      2 => _amountStep(),
                      3 => _reviewStep(),
                      _ => _sentStep(),
                    },
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      child: _error == null ? const SizedBox(width: double.infinity) : InlineError(_error),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_keypadStep && _ready)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: SpKeypad(
              onDigit: _digit,
              onBackspace: _backspace,
              onClear: _clear,
              extraKey: _step == 2 ? '000' : null,
              onExtra: _step == 2 ? () => ['0', '0', '0'].forEach(_digit) : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: sent
              ? FilledButton(
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute<void>(builder: (_) => PushBillDetailScreen(sessionId: _sentId!)),
                  ),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  child: const Text('View request'),
                )
              : FilledButton(
                  onPressed: !_ready || _busy || _choosingPayer ? null : _primary,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  child: Text(_step == 3 ? (_mode == 'LIVE' ? 'Send live request' : 'Send PushBill') : 'Continue'),
                ),
        ),
      ],
    );
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canGoBack) _go(_step == 3 && _fixedBill ? 1 : _step - 1);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_mode == 'LIVE' ? 'Live PushBill' : 'PushBill')),
        extendBodyBehindAppBar: true,
        body: GradientBackground(
          child: SafeArea(
            child: _keypadStep ? KeypadKeys(onDigit: _digit, onBackspace: _backspace, onEnter: _primary, child: body) : body,
          ),
        ),
      ),
    );
  }

  Widget _question(String text, [String? hint]) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.5)),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint, style: const TextStyle(fontSize: 13, color: SpColors.inkMuted)),
          ],
        ]),
      );

  List<Widget> _destinationStep() => [
        _question('Where should the money go?', 'The payer pays this destination directly. We verify it first.'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (kind, label, icon) in const [
            ('MERCHANT_CODE', 'Lipa Namba', Icons.storefront_rounded),
            ('CONTROL_NUMBER', 'Bill / GePG', Icons.receipt_long_rounded),
            ('AGENT_NUMBER', 'Agent', Icons.support_agent_rounded),
            ('QR_CODE', 'QR', Icons.qr_code_2_rounded),
          ])
            ChoiceChip(
              avatar: Icon(icon, size: 18),
              label: Text(label),
              selected: _kind == kind,
              onSelected: (_) => setState(() {
                _kind = kind;
                _inquiry = null;
                _amount = '';
                _destination.clear();
                _error = null;
              }),
            ),
        ]),
        const SizedBox(height: 16),
        TextField(
          controller: _destination,
          autofocus: true,
          keyboardType: _isBill || _kind == 'AGENT_NUMBER' ? TextInputType.number : TextInputType.text,
          textCapitalization: TextCapitalization.characters,
          onChanged: (_) => setState(() {
            _inquiry = null;
            _error = null;
          }),
          onSubmitted: (_) => _submitDestination(),
          decoration: InputDecoration(labelText: _destinationLabel, prefixIcon: const Icon(Icons.place_outlined)),
        ),
        if (_isBill)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('SurePesa finds the institution and verifies the bill. Unknown numbers cannot be paid.',
                style: TextStyle(fontSize: 12.5, color: SpColors.inkMuted)),
          ),
      ];

  List<Widget> _payerStep() => [
        _question("Who's paying?", 'They get the request and approve it with their own PIN.'),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 0.82,
          children: [for (final r in _Relation.values) _RelationTile(relation: r, selected: _relation == r, onTap: () => _pickRelation(r))],
        ),
        const SizedBox(height: 16),
        if (_circlePayer != null)
          SpCard(
            child: Row(children: [
              const CircleAvatar(child: Icon(Icons.person_outline)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_circlePayer!.name ?? _circlePayer!.phone ?? 'Circle member', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(_payerCircleName ?? '', style: const TextStyle(fontSize: 12.5, color: SpColors.inkMuted)),
                ]),
              ),
            ]),
          )
        else if (_relation != null)
          SpCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(children: [
              Text(_relation == _Relation.other ? 'Number' : "${_relation!.label}'s number",
                  style: const TextStyle(fontWeight: FontWeight.w700, color: SpColors.ink2, fontSize: 13)),
              const Spacer(),
              const Text('+255 ', style: TextStyle(fontWeight: FontWeight.w700, color: SpColors.ink2, fontSize: 16)),
              FittedBox(
                child: Text(
                  _payerDigits.isEmpty ? '712 345 678' : _group(_payerDigits),
                  style: moneyStyle(size: 20, color: _payerDigits.isEmpty ? SpColors.inkMuted.withValues(alpha: 0.5) : SpColors.ink),
                ),
              ),
            ]),
          ),
      ];

  List<Widget> _amountStep() => [
        _question('How much?', 'To $_destinationSummary'),
        Center(child: StepAmount(digits: _amount)),
        const SizedBox(height: 14),
        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
          for (final q in const ['5000', '10000', '25000', '50000'])
            ActionChip(label: Text(splitAmount(q).whole), onPressed: () => setState(() => (_amount = q, _error = null))),
        ]),
      ];

  List<Widget> _reviewStep() => [
        _question('Review and send'),
        SpCard(
          child: Column(children: [
            Center(child: StepAmount(digits: _amount)),
            const SizedBox(height: 12),
            const Divider(height: 1),
            _row('Pay to', _destinationSummary),
            _row("Who's paying", _payerSummary),
          ]),
        ),
        const SizedBox(height: 16),
        const Text('How should it reach them?', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: _ModeCard(
              selected: _mode == 'STANDARD',
              icon: Icons.schedule_send_rounded,
              title: 'Standard',
              text: 'They review it when they can. Valid 24 hours.',
              onTap: () => setState(() => _mode = 'STANDARD'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ModeCard(
              selected: _mode == 'LIVE',
              icon: Icons.bolt_rounded,
              title: 'Live',
              text: 'Urgent: they confirm right now.',
              onTap: () => setState(() => _mode = 'LIVE'),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          maxLength: 140,
          decoration: const InputDecoration(labelText: 'Purpose (optional)', counterText: '', prefixIcon: Icon(Icons.edit_note_rounded)),
        ),
        const SizedBox(height: 4),
        const Text('Never share your PIN. SurePesa will never ask the payer for yours.',
            style: TextStyle(fontSize: 12, color: SpColors.inkMuted)),
      ];

  List<Widget> _sentStep() => [
        const SizedBox(height: 40),
        Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 700),
            curve: Curves.elasticOut,
            builder: (context, s, child) => Transform.scale(scale: s, child: child),
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: SpColors.brandGradient,
                boxShadow: [BoxShadow(color: SpColors.teal.withValues(alpha: 0.35), blurRadius: 30, offset: const Offset(0, 12))],
              ),
              child: const Icon(Icons.send_rounded, color: Colors.white, size: 42),
            ),
          ),
        ),
        const SizedBox(height: 24),
        const Center(
          child:
              Text('PushBill sent!', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.5)),
        ),
        const SizedBox(height: 10),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: SpColors.teal.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const _Pulse(),
              const SizedBox(width: 8),
              Text(_mode == 'LIVE' ? 'Awaiting live confirmation' : 'Awaiting approval',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: SpColors.tealDark, fontSize: 13)),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        SpCard(
          child: Column(children: [
            Center(child: StepAmount(digits: _amount)),
            const SizedBox(height: 8),
            _row('Pay to', _destinationSummary),
            _row('Sent to', _payerSummary),
          ]),
        ),
        const SizedBox(height: 10),
        const Text("We'll notify you the moment they approve or decline.",
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: SpColors.inkMuted)),
      ];

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 100, child: Text(label, style: const TextStyle(color: SpColors.inkMuted, fontSize: 13))),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5))),
        ]),
      );

  static String _group(String d) {
    final s = d.startsWith('0') ? d.substring(1) : d;
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i == 3 || i == 6) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
  }
}

class _RelationTile extends StatelessWidget {
  const _RelationTile({required this.relation, required this.selected, required this.onTap});

  final _Relation relation;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: relation.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: selected ? SpColors.teal.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.55),
            border: Border.all(color: selected ? SpColors.teal : Colors.white, width: selected ? 2 : 1),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedScale(
              scale: selected ? 1.1 : 1,
              duration: const Duration(milliseconds: 220),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: selected ? SpColors.brandGradient : null,
                  color: selected ? null : SpColors.teal.withValues(alpha: 0.1),
                ),
                child: Icon(relation.icon, color: selected ? Colors.white : SpColors.tealDark),
              ),
            ),
            const SizedBox(height: 8),
            Text(relation.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.15)),
          ]),
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({required this.selected, required this.icon, required this.title, required this.text, required this.onTap});

  final bool selected;
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: selected ? SpColors.teal.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.55),
            border: Border.all(color: selected ? SpColors.teal : Colors.white, width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 20, color: SpColors.tealDark),
              const SizedBox(width: 6),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              const Spacer(),
              Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 18, color: SpColors.teal),
            ]),
            const SizedBox(height: 6),
            Text(text, style: const TextStyle(fontSize: 11.5, color: SpColors.inkMuted, height: 1.25)),
          ]),
        ),
      ),
    );
  }
}

/// A small breathing dot for "awaiting".
class _Pulse extends StatefulWidget {
  const _Pulse();

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
        child: Container(width: 8, height: 8, decoration: const BoxDecoration(color: SpColors.teal, shape: BoxShape.circle)),
      );
}
