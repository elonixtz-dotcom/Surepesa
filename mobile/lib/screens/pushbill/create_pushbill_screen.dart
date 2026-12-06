import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/format.dart';
import '../../widgets/feature_journey.dart';

import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../services/payments_api.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import 'pushbill_detail_screen.dart';

/// Starts a PushBill request: where to pay, how much, and who should pay it.
/// The server verifies the destination before the payer is ever notified.
class CreatePushBillScreen extends StatefulWidget {
  const CreatePushBillScreen({super.key, this.initialMode = 'STANDARD', this.initialPayer, this.initialCircleName, this.initialDestinationKind, this.initialDestination, this.initialAmount});

  final CircleMemberView? initialPayer;
  final String? initialCircleName;

  final String initialMode;
  final String? initialDestinationKind, initialDestination, initialAmount;

  @override
  State<CreatePushBillScreen> createState() => _CreatePushBillScreenState();
}

class _CreatePushBillScreenState extends State<CreatePushBillScreen> {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _payerPhone = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _kind = 'MERCHANT_CODE';
  bool _busy = false;
  late String _mode = widget.initialMode == 'LIVE' ? 'LIVE' : 'STANDARD';
  String? _requestKey;
  String? _requestFingerprint;
  Map<String, dynamic>? _inquiry;
  bool _lookingUp = false;
  late CircleMemberView? _circlePayer = widget.initialPayer;
  late String? _payerCircleName = widget.initialCircleName;
  bool _choosingPayer = false;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _kind = widget.initialDestinationKind ?? 'MERCHANT_CODE';
    _destination.text = widget.initialDestination ?? '';
    _amount.text = widget.initialAmount ?? '';
  }

  bool get _working => _busy || _lookingUp || _choosingPayer;

  void _next() {
    if (_working || !_form.currentState!.validate()) return;
    if (_step == 0 && _isBill && _inquiry?['status'] != 'VERIFIED') {
      showError(context, 'Verify the bill before continuing.');
      return;
    }
    FocusScope.of(context).unfocus();
    journeyFeedback();
    setState(() => _step++);
  }

  Future<void> _pastePhone() async {
    final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted || _working || value == null) return;
    final phone = toE164(value);
    if (!isTzMobile(phone)) { showError(context, 'Copy a valid Tanzanian mobile number first.'); return; }
    setState(() { _circlePayer = null; _payerCircleName = null; _payerPhone.text = phone; });
  }

  Future<void> _chooseCirclePayer() async {
    if (_choosingPayer || _busy) return;
    final app = AppScope.read(context);
    setState(() => _choosingPayer = true);
    try {
      final circles = (await app.circles.list()).where((c) => c.status == 'ACTIVE').toList();
      if (!mounted) return;
      if (circles.isEmpty) {
        showError(context, 'You have no active Circles yet. You can enter a phone number instead.');
        return;
      }
      final circle = await showModalBottomSheet<CircleSummary>(context: context, builder: (context) => SafeArea(child: ListView(
        shrinkWrap: true,
        children: [const ListTile(title: Text('Choose a Circle')), ...circles.map((c) => ListTile(leading: const Icon(Icons.groups_outlined), title: Text(c.name), subtitle: Text('${c.memberCount} members'), onTap: () => Navigator.pop(context, c)))],
      )));
      if (!mounted || circle == null) return;
      final detail = await app.circles.get(circle.id);
      if (!mounted) return;
      final members = detail.members.where((m) => m.userId != app.me?.id).toList();
      final member = await showModalBottomSheet<CircleMemberView>(context: context, builder: (context) => SafeArea(child: ListView(
        shrinkWrap: true,
        children: [ListTile(title: Text(circle.name)), if (members.isEmpty) const ListTile(title: Text('No other active members')), ...members.map((m) => ListTile(leading: const CircleAvatar(child: Icon(Icons.person_outline)), title: Text(m.name ?? m.phone ?? 'Circle member'), subtitle: Text(m.role), onTap: () => Navigator.pop(context, m)))],
      )));
      if (mounted && member != null) setState(() { _circlePayer = member; _payerCircleName = circle.name; _payerPhone.clear(); });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _choosingPayer = false);
    }
  }
  bool get _isBill => _kind == 'CONTROL_NUMBER';
  bool get _fixedBill => _isBill && _inquiry?['amountType'] == 'FIXED';

  Future<void> _lookupBill() async {
    if (_busy || _lookingUp || !_isBill) return;
    if (!RegExp(r'^[0-9]{4,40}$').hasMatch(_destination.text.replaceAll(RegExp(r'\s+'), ''))) {
      showError(context, 'Enter a valid control number.');
      return;
    }
    final reference = _destination.text.trim();
    setState(() { _lookingUp = true; _inquiry = null; _amount.clear(); });
    try {
      final bill = await AppScope.read(context).pushBills.inquireControlNumber(reference);
      if (!mounted || !_isBill || _destination.text.trim() != reference) return;
      setState(() {
        _inquiry = bill;
        if (bill['status'] == 'VERIFIED' && bill['amountType'] == 'FIXED') {
          _amount.text = (bill['amount'] as Map?)?['value']?.toString() ?? '';
        }
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  @override
  void dispose() {
    _destination.dispose();
    _payerPhone.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  String get _destinationLabel => switch (_kind) {
        'CONTROL_NUMBER' => 'Control number',
        'QR_CODE' => 'QR token',
        'AGENT_NUMBER' => 'Agent number',
        _ => 'Lipa Namba / merchant code',
      };

  Future<void> _submit() async {
    if (_working || !_form.currentState!.validate()) return;
    if (_destination.text.trim().length < 3 ||
        !RegExp(r'^[0-9]{1,15}(\.[0-9]{1,2})?$').hasMatch(_amount.text.trim()) ||
        (double.tryParse(_amount.text.trim()) ?? 0) <= 0 ||
        (_circlePayer == null && !isTzMobile(toE164(_payerPhone.text)))) {
      showError(context, 'Please check the destination, amount and payer.');
      return;
    }
    if (_isBill && _inquiry?['status'] != 'VERIFIED') {
      showError(context, 'Verify the bill before sending a request.');
      return;
    }
    final destination = _isBill ? _inquiry!['id'] as String : _destination.text.trim();
    final label = _isBill ? '${(_inquiry!["biller"] as Map)["name"]} · ${_inquiry!["reference"]} · ${_inquiry!["beneficiaryName"] ?? ""}' : _destination.text.trim();
    final payerLabel = _circlePayer == null ? toE164(_payerPhone.text) : '${_circlePayer!.name ?? _circlePayer!.phone ?? "Circle member"} ($_payerCircleName)';
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Review request'),
      content: Text('$_mode PushBill\nDestination: $label\nAmount: TZS ${_amount.text.trim()}\nPayer: $payerLabel\nThe server verifies the destination before sending.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Edit')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send request'))],
    ));
    if (!mounted || confirmed != true || _busy) return;
    final fingerprint = [_mode, _kind, destination, _circlePayer?.userId ?? toE164(_payerPhone.text), _amount.text.trim(), _note.text.trim()].join('|');
    if (_requestFingerprint != fingerprint) {
      _requestFingerprint = fingerprint;
      _requestKey = newIdempotencyKey();
    }
    setState(() => _busy = true);
    try {
      final session = await AppScope.read(context).pushBills.create(
            mode: _mode,
            idempotencyKey: _requestKey,
            destinationKind: _kind,
            destination: destination,
            payerPhone: _circlePayer == null ? toE164(_payerPhone.text) : null,
            payerUserId: _circlePayer?.userId,
            amount: _amount.text.trim(),
            note: _note.text.trim(),
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => PushBillDetailScreen(sessionId: session.id)),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = _mode == 'LIVE' ? const Color(0xFF2761A8) : pushBillBlue;
    const dark = Color(0xFF101B32);
    const labels = ['Payment', 'Payer', 'Review'];
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Theme(data: journeyTheme(context, accent, dark), child: Builder(builder: (context) => Scaffold(
      appBar: AppBar(title: const Text('PushBill')),
      body: SafeArea(child: Column(children: [
        Expanded(child: ListView(padding: const EdgeInsets.all(20), children: [
          JourneySteps(step: _step, labels: labels, accent: accent),
          const SizedBox(height: 16),
          JourneyHero(title: ['What needs paying?', 'Who can help?', 'Ready when you are.'][_step],
            subtitle: ['Start with the payment destination and amount.', 'Connect with someone you trust — in or outside your Circles.', 'Choose the timing, then review the details before sending.'][_step],
            icon: [Icons.receipt_long_outlined, Icons.people_outline_rounded, Icons.shield_outlined][_step], accent: accent, dark: dark, eyebrow: 'SUREPESA / PUSHBILL'),
          const SizedBox(height: 20),
          if (_working) ...[
            JourneyProgress(label: _busy ? 'Sending your secure request…' : _lookingUp ? 'Verifying bill details…' : 'Finding your Circle members…', accent: accent),
            const SizedBox(height: 12),
          ],
          Form(key: _form, child: TweenAnimationBuilder<double>(
            key: ValueKey(_step), tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0), duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
            builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_step == 0) ...[
              DropdownButtonFormField<String>(
                value: _kind,
                decoration: const InputDecoration(labelText: 'Payment destination'),
                items: const [
                  DropdownMenuItem(value: 'QR_CODE', child: Text('QR token')),
                  DropdownMenuItem(value: 'MERCHANT_CODE', child: Text('Lipa Namba')),
                  DropdownMenuItem(value: 'AGENT_NUMBER', child: Text('Agent')),
                  DropdownMenuItem(value: 'CONTROL_NUMBER', child: Text('Bill / control number')),
                ],
                onChanged: _working ? null : (s) {
                  if (s == null) return;
                  setState(() { _kind = s; _inquiry = null; _destination.clear(); _amount.clear(); });
                },
              ),
              const SizedBox(height: 16),
              if (_isBill) const InfoNotice(text: 'Enter the control number. SurePesa will identify the institution and verify the bill. Unknown numbers cannot be paid.'),
              TextFormField(
                enabled: !_busy && !_lookingUp,
                onChanged: (_) { if (_isBill) setState(() { _inquiry = null; _amount.clear(); }); },
                controller: _destination,
                decoration: InputDecoration(labelText: _destinationLabel),
                validator: (v) => (v == null || v.trim().length < 3) ? 'Enter the destination' : null,
              ),
              const SizedBox(height: 12),
              if (_isBill) ...[
                OutlinedButton(onPressed: _busy || _lookingUp ? null : _lookupBill, child: Text(_lookingUp ? 'Checking…' : 'Find institution and verify bill')),
                if (_inquiry != null) ...[
                  if (_inquiry!['status'] == 'VERIFIED')
                    SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Verified bill details (sandbox)', style: TextStyle(fontWeight: FontWeight.bold)),
                      Text((_inquiry!['biller'] as Map)['name'].toString()),
                      Text('Reference: ${_inquiry!["reference"]}'),
                      if (_inquiry!['beneficiaryName'] != null) Text('Beneficiary: ${_inquiry!["beneficiaryName"]}'),
                      if (_inquiry!['description'] != null) Text(_inquiry!['description'].toString()),
                      if (_inquiry!['amount'] != null) Text('Bill amount: ${(_inquiry!["amount"] as Map)["formatted"]}'),
                      if (_inquiry!['minAmount'] != null) Text('Minimum: ${(_inquiry!["minAmount"] as Map)["formatted"]}'),
                      if (_inquiry!['maxAmount'] != null) Text('Maximum: ${(_inquiry!["maxAmount"] as Map)["formatted"]}'),
                      if (_inquiry!['validUntil'] != null) Text('Valid until: ${_inquiry!["validUntil"]}'),
                    ]))
                  else Text(_inquiry!['failureReason']?.toString() ?? 'This bill cannot be paid.'),
                ],
                const SizedBox(height: 12),
              ],
              TextFormField(
                enabled: !_busy && !_lookingUp,
                readOnly: _fixedBill,
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (TZS)'),
                validator: (v) {
                  final value = v?.trim() ?? '';
                  if (!RegExp(r'^[0-9]{1,15}(\.[0-9]{1,2})?$').hasMatch(value)) return 'Enter a valid amount';
                  final parsed = double.tryParse(value);
                  return (parsed == null || !parsed.isFinite || parsed <= 0) ? 'Enter a valid amount' : null;
                },
              ),
              const SizedBox(height: 12),

              ] else if (_step == 1) ...[
              const Text('Select a Circle member or enter any supported mobile number. Circle membership is optional.'),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: _busy || _choosingPayer ? null : _chooseCirclePayer, icon: const Icon(Icons.groups_outlined), label: Text(_choosingPayer ? 'Loading Circles…' : 'Choose from Circles')),
              if (_circlePayer != null)
                ListTile(leading: const CircleAvatar(child: Icon(Icons.person_outline)), title: Text(_circlePayer!.name ?? _circlePayer!.phone ?? 'Circle member'), subtitle: Text(_payerCircleName ?? ''), trailing: IconButton(icon: const Icon(Icons.close), onPressed: _busy ? null : () => setState(() { _circlePayer = null; _payerCircleName = null; })))
              else TextFormField(
                enabled: !_busy && !_choosingPayer,
                controller: _payerPhone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Payer phone number', hintText: '0712 345 678'),
                validator: (v) =>
                    isTzMobile(toE164(v ?? '')) ? null : 'Enter a valid Tanzanian mobile number',
              ),
              const SizedBox(height: 12),
              if (_circlePayer == null) OutlinedButton.icon(onPressed: _working ? null : _pastePhone, icon: const Icon(Icons.content_paste_rounded), label: const Text('Paste number from contacts')),

              ] else ...[
                SegmentedButton<String>(
                  segments: const [ButtonSegment(value: 'STANDARD', label: Text('Standard')), ButtonSegment(value: 'LIVE', label: Text('Live'))],
                  selected: {_mode}, onSelectionChanged: _busy ? null : (s) { journeyFeedback(); setState(() => _mode = s.first); },
                ),
                const SizedBox(height: 12),
                InfoNotice(text: _mode == 'STANDARD' ? 'Send now, payer reviews later. Normally valid for 24 hours.' : 'An urgent request for immediate review. Never share your PIN.'),
                const SizedBox(height: 12),
                SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  DetailRow(label: 'Destination', value: _destination.text),
                  DetailRow(label: 'Amount', value: 'TZS ${_amount.text}'),
                  DetailRow(label: 'Payer', value: _circlePayer?.name ?? _circlePayer?.phone ?? toE164(_payerPhone.text)),
                ])),
                const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                enabled: !_busy,
                maxLength: 140,
                decoration: const InputDecoration(labelText: 'Purpose (optional)', counterText: ''),
              ),

              ],
            ]),
          )),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: Row(children: [
          if (_step > 0) ...[OutlinedButton(onPressed: _working ? null : () { journeyFeedback(); setState(() => _step--); }, child: const Text('Back')), const SizedBox(width: 10)],
          Expanded(child: BusyButton(label: _step == 2 ? 'Review & send' : 'Continue', busy: _busy, onPressed: _working ? null : (_step == 2 ? _submit : _next))),
        ])),
      ])),
    )));
  }
}
