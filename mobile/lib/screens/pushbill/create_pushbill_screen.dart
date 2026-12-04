import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/bill_models.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import 'pushbill_detail_screen.dart';

/// Starts a PushBill request: where to pay (merchant, agent, QR or a bill), how much, who pays,
/// and how fast. The server verifies the destination before the payer is ever notified.
class CreatePushBillScreen extends StatefulWidget {
  const CreatePushBillScreen({super.key});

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
  String _mode = 'LIVE';
  int _validityHours = 24;
  bool _busy = false;

  List<Biller>? _billers;
  Biller? _biller;
  BillInquiry? _inquiry;

  @override
  void dispose() {
    for (final c in [_destination, _payerPhone, _amount, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _isBill => _kind == 'CONTROL_NUMBER';
  bool get _amountRequired => !(_isBill && (_inquiry?.fixedAmount ?? false));

  String get _destinationLabel => switch (_kind) {
        'QR_CODE' => 'QR token',
        'AGENT_NUMBER' => 'Agent number',
        'CONTROL_NUMBER' => _biller?.referenceLabel ?? 'Control or meter number',
        _ => 'Lipa Namba / merchant code',
      };

  Future<void> _pickKind(String kind) async {
    setState(() => (_kind = kind, _inquiry = null));
    if (kind == 'CONTROL_NUMBER' && _billers == null) {
      try {
        final billers = await AppScope.read(context).bills.billers();
        if (mounted) setState(() => (_billers = billers, _biller = billers.isEmpty ? null : billers.first));
      } catch (e) {
        if (mounted) showError(context, e);
      }
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final app = AppScope.read(context);
    setState(() => _busy = true);
    try {
      var destination = _destination.text.trim();
      if (_isBill) {
        // The bill is verified first; the request then points at that verified inquiry.
        final inquiry = _inquiry ?? await app.bills.inquire(_biller!.code, destination.replaceAll(' ', ''));
        if (!mounted) return;
        setState(() => _inquiry = inquiry);
        if (!inquiry.payable) {
          showError(context, inquiry.failureReason ?? 'The biller did not recognise that number');
          return;
        }
        if (inquiry.fixedAmount == false && _amount.text.trim().isEmpty) {
          showError(context, 'Enter the amount to pay');
          return;
        }
        destination = inquiry.id;
      }
      final session = await app.pushBills.create(
        destinationKind: _kind,
        destination: destination,
        payerPhone: _payerPhone.text.trim(),
        amount: _amountRequired ? _amount.text.trim() : null,
        note: _note.text.trim(),
        mode: _mode,
        validityHours: _mode == 'STANDARD' ? _validityHours : null,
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
    final i = _inquiry;
    return PayScaffold(
      title: 'Ask someone to pay',
      bottom: BusyButton(label: 'Send request', busy: _busy, onPressed: _submit),
      children: [
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('How soon?', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: SpColors.ink2)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: _ModeCard(
                    selected: _mode == 'LIVE',
                    icon: Icons.bolt_rounded,
                    title: 'Live',
                    text: 'At the till now. Expires in minutes.',
                    onTap: () => setState(() => _mode = 'LIVE'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ModeCard(
                    selected: _mode == 'STANDARD',
                    icon: Icons.inbox_rounded,
                    title: 'Standard',
                    text: 'Waits in their inbox, up to 48 hours.',
                    onTap: () => setState(() => _mode = 'STANDARD'),
                  ),
                ),
              ]),
              if (_mode == 'STANDARD') ...[
                const SizedBox(height: 10),
                Row(children: [
                  const Expanded(child: Text('Valid for', style: TextStyle(color: SpColors.ink2))),
                  DropdownButton<int>(
                    value: _validityHours,
                    underline: const SizedBox.shrink(),
                    items: const [6, 12, 24, 48].map((h) => DropdownMenuItem(value: h, child: Text('$h hours'))).toList(),
                    onChanged: (v) => setState(() => _validityHours = v ?? 24),
                  ),
                ]),
              ],
              const SizedBox(height: 18),
              const Text('Pay to', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: SpColors.ink2)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'MERCHANT_CODE', label: Text('Lipa')),
                  ButtonSegment(value: 'CONTROL_NUMBER', label: Text('Bill')),
                  ButtonSegment(value: 'AGENT_NUMBER', label: Text('Agent')),
                  ButtonSegment(value: 'QR_CODE', label: Text('QR')),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => _pickKind(s.first),
              ),
              const SizedBox(height: 14),
              if (_isBill) ...[
                if (_billers == null)
                  const LinearProgressIndicator()
                else
                  DropdownButtonFormField<Biller>(
                    initialValue: _biller,
                    decoration: const InputDecoration(labelText: 'Biller'),
                    items: _billers!.map((b) => DropdownMenuItem(value: b, child: Text(b.name))).toList(),
                    onChanged: (b) => setState(() => (_biller = b, _inquiry = null)),
                    validator: (b) => b == null ? 'Choose the biller' : null,
                  ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _destination,
                decoration: InputDecoration(labelText: _destinationLabel),
                onChanged: (_) {
                  if (_inquiry != null) setState(() => _inquiry = null);
                },
                validator: (v) => (v == null || v.trim().length < 3) ? 'Enter the destination' : null,
              ),
              if (i != null && i.payable) ...[
                const SizedBox(height: 10),
                InfoNotice(
                  icon: Icons.verified_rounded,
                  tone: PillTone.positive,
                  text: '${i.beneficiaryName ?? i.biller.name}${i.fixedAmount ? ' · ${i.amount!.formatted} due' : ''}',
                ),
              ],
              const SizedBox(height: 12),
              if (_amountRequired)
                TextFormField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Amount (TZS)',
                    helperText: _isBill && i == null ? 'Leave empty if the bill has a fixed amount' : null,
                  ),
                  validator: (v) {
                    if (_isBill && (v == null || v.trim().isEmpty)) return null; // checked after the lookup
                    final parsed = double.tryParse(v?.trim() ?? '');
                    return (parsed == null || parsed <= 0) ? 'Enter a valid amount' : null;
                  },
                ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _payerPhone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Payer phone (+2557…)', hintText: '+255712345678'),
                validator: (v) =>
                    RegExp(r'^\+255[67]\d{8}$').hasMatch(v?.trim() ?? '') ? null : 'Use the format +2557XXXXXXXX',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                maxLength: 140,
                decoration: const InputDecoration(labelText: 'Purpose (optional)', counterText: ''),
              ),
              const SizedBox(height: 8),
              const InfoNotice(
                icon: Icons.shield_outlined,
                tone: PillTone.neutral,
                text: 'The payer sees the verified merchant or bill and the amount, and pays with their own PIN. '
                    'A quick call is offered, and required when our risk checks ask for it. Never share a PIN.',
              ),
            ],
          ),
        ),
      ],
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
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? SpColors.mint : SpColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? SpColors.teal : SpColors.border, width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: selected ? SpColors.teal : SpColors.ink2),
            const SizedBox(height: 6),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(text, style: const TextStyle(fontSize: 12, color: SpColors.ink2, height: 1.3)),
          ]),
        ),
      );
}
