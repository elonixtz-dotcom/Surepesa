import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../services/payments_api.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import 'pushbill_detail_screen.dart';

/// Starts a PushBill request: where to pay, how much, and who should pay it.
/// The server verifies the destination before the payer is ever notified.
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
  bool _busy = false;
  String _mode = 'STANDARD';
  String? _requestKey;
  String? _requestFingerprint;
  List<Map<String, dynamic>> _billers = [];
  String? _billerCode;
  Map<String, dynamic>? _inquiry;
  bool _lookingUp = false;
  bool get _isBill => _kind == 'CONTROL_NUMBER';
  bool get _fixedBill => _isBill && _inquiry?['amountType'] == 'FIXED';

  Future<void> _loadBillers() async {
    try {
      final billers = await AppScope.read(context).pushBills.billers();
      if (mounted) setState(() => _billers = billers);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _lookupBill() async {
    if (_billerCode == null || _destination.text.trim().length < 4 || _lookingUp) return;
    final code = _billerCode!;
    final reference = _destination.text.trim();
    setState(() { _lookingUp = true; _inquiry = null; _amount.clear(); });
    try {
      final bill = await AppScope.read(context).pushBills.inquireBill(code, reference);
      if (!mounted || !_isBill || _billerCode != code || _destination.text.trim() != reference) return;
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
        'CONTROL_NUMBER' => 'Control / account number',
        'QR_CODE' => 'QR token',
        'AGENT_NUMBER' => 'Agent number',
        _ => 'Lipa Namba / merchant code',
      };

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_busy || _lookingUp) return;
    if (_isBill && _inquiry?['status'] != 'VERIFIED') {
      showError(context, 'Verify the bill before sending a request.');
      return;
    }
    final destination = _isBill ? _inquiry!['id'] as String : _destination.text.trim();
    final label = _isBill ? '${(_inquiry!["biller"] as Map)["name"]} · ${_inquiry!["reference"]} · ${_inquiry!["beneficiaryName"] ?? ""}' : _destination.text.trim();
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Review request'),
      content: Text('$_mode PushBill\nDestination: $label\nAmount: TZS ${_amount.text.trim()}\nPayer: ${_payerPhone.text.trim()}\nThe server verifies the destination before sending.'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Edit')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send request'))],
    ));
    if (!mounted || confirmed != true || _busy) return;
    final fingerprint = [_mode, _kind, destination, _payerPhone.text.trim(), _amount.text.trim(), _note.text.trim()].join('|');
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
            payerPhone: _payerPhone.text.trim(),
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
    return PayScaffold(
      title: 'Ask someone to pay',
      bottom: BusyButton(label: 'Review request', busy: _busy, onPressed: _submit),
      children: [
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'STANDARD', label: Text('Standard')), ButtonSegment(value: 'LIVE', label: Text('Live'))],
          selected: {_mode},
          onSelectionChanged: _busy ? null : (s) => setState(() => _mode = s.first),
        ),
        const SizedBox(height: 12),
        InfoNotice(text: _mode == 'STANDARD' ? 'Send a request for the payer to review later. No call is required. Normally valid for 24 hours.' : 'Send an urgent request for immediate review. Never share your PIN.'),
        const SizedBox(height: 20),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'QR_CODE', label: Text('QR'), icon: Icon(Icons.qr_code_2_rounded)),
                  ButtonSegment(value: 'MERCHANT_CODE', label: Text('Lipa Namba')),
                  ButtonSegment(value: 'AGENT_NUMBER', label: Text('Agent')),
                  ButtonSegment(value: 'CONTROL_NUMBER', label: Text('Bill')),
                ],
                selected: {_kind},
                onSelectionChanged: _busy || _lookingUp ? null : (s) {
                  setState(() { _kind = s.first; _inquiry = null; _destination.clear(); _amount.clear(); });
                  if (_isBill) _loadBillers();
                },
              ),
              const SizedBox(height: 16),
              if (_isBill) ...[
                DropdownButtonFormField<String>(
                  value: _billerCode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Biller'),
                  items: _billers.map((b) => DropdownMenuItem<String>(value: b['code'] as String, child: Text(b['name'].toString()))).toList(),
                  onChanged: _busy || _lookingUp ? null : (value) => setState(() { _billerCode = value; _inquiry = null; _amount.clear(); }),
                ),
                if (_billers.isEmpty) TextButton(onPressed: _loadBillers, child: const Text('Reload billers')),
              ],
              TextFormField(
                enabled: !_busy && !_lookingUp,
                onChanged: (_) { if (_isBill) setState(() { _inquiry = null; _amount.clear(); }); },
                controller: _destination,
                decoration: InputDecoration(labelText: _destinationLabel),
                validator: (v) => (v == null || v.trim().length < 3) ? 'Enter the destination' : null,
              ),
              const SizedBox(height: 12),
              if (_isBill) ...[
                OutlinedButton(onPressed: _busy || _lookingUp ? null : _lookupBill, child: Text(_lookingUp ? 'Checking…' : 'Verify bill')),
                if (_inquiry != null) ...[
                  if (_inquiry!['status'] == 'VERIFIED')
                    SpCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Verified bill details', style: TextStyle(fontWeight: FontWeight.bold)),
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
                readOnly: _fixedBill,
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (TZS)'),
                validator: (v) {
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
            ],
          ),
        ),
      ],
    );
  }
}
