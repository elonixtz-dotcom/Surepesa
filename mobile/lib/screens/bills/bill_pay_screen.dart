import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../services/payments_api.dart';
import '../../state/app_state.dart';
import '../../state/bill_models.dart';
import '../../state/funds.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import '../pay/pin_sheet.dart';
import '../pay/receipt_screen.dart';

/// One bill: type the reference, see the biller's verified details, choose the amount if the
/// bill allows it, then authorise with the PIN. Nothing is paid until the PIN step.
class BillPayScreen extends StatefulWidget {
  const BillPayScreen({super.key, required this.biller, this.reference});

  final Biller biller;
  final String? reference;

  @override
  State<BillPayScreen> createState() => _BillPayScreenState();
}

class _BillPayScreenState extends State<BillPayScreen> {
  late final _reference = TextEditingController(text: widget.reference ?? '');
  final _amount = TextEditingController();
  BillInquiry? _inquiry;
  bool _busy = false;
  bool _save = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.reference != null) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _reference.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final ref = _reference.text.replaceAll(' ', '');
    if (ref.length < 4) {
      setState(() => _error = 'Enter your ${widget.biller.referenceLabel.toLowerCase()}');
      return;
    }
    setState(() => (_busy = true, _error = null, _inquiry = null));
    try {
      final inquiry = await AppScope.read(context).bills.inquire(widget.biller.code, ref);
      if (!mounted) return;
      setState(() {
        _inquiry = inquiry;
        if (!inquiry.payable) _error = inquiry.failureReason ?? 'This bill cannot be paid.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Decimal amount the customer will pay, or null when invalid. Fixed bills ignore the input.
  String? _chosenAmount(BillInquiry i) {
    if (i.fixedAmount) return i.amount!.value;
    final raw = _amount.text.replaceAll(',', '').trim();
    final v = double.tryParse(raw);
    if (v == null || v <= 0) return null;
    final min = double.tryParse(i.minAmount?.value ?? '');
    final max = double.tryParse(i.maxAmount?.value ?? '');
    if (min != null && v < min) return null;
    if (max != null && v > max) return null;
    return raw;
  }

  Future<void> _pay() async {
    final i = _inquiry!;
    final amount = _chosenAmount(i);
    if (amount == null) {
      setState(() => _error = i.minAmount != null && i.maxAmount != null
          ? 'Enter an amount from ${i.minAmount!.formatted} to ${i.maxAmount!.formatted}'
          : 'Enter a valid amount');
      return;
    }
    final short = shortfallMessage(AppScope.read(context).me?.walletIn('TZS'), amount);
    if (short != null) {
      HapticFeedback.mediumImpact();
      setState(() => _error = short);
      return;
    }
    setState(() => _error = null);
    final app = AppScope.read(context);
    final key = newIdempotencyKey();
    final result = await showPinSheet(
      context,
      summary: 'Pay ${i.fixedAmount ? i.amount!.formatted : formatMoney(amount, 'TZS')} to ${i.biller.name}\n'
          '${i.beneficiaryName ?? i.reference}',
      submit: (pin) => app.bills.pay(inquiryId: i.id, pin: pin, idempotencyKey: key, amount: i.fixedAmount ? null : amount),
    );
    if (result == null || !mounted) return;
    if (!result.succeeded) {
      setState(() => _error = result.failureReason ?? 'The biller did not accept the payment. No money was taken.');
      return;
    }
    await app.paymentMade();
    if (_save) {
      try {
        await app.bills.save(billerCode: i.biller.code, reference: i.reference, nickname: i.beneficiaryName);
      } catch (_) {
        // Already saved, or saving failed: the payment itself went through.
      }
    }
    try {
      final receipt = await app.payments.receipt(result.reference);
      if (mounted) await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => ReceiptScreen(receipt: receipt)));
    } catch (_) {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _inquiry;
    final verified = i != null && i.payable;
    return PayScaffold(
      title: widget.biller.name,
      bottom: verified
          ? BusyButton(label: 'Pay bill', busy: _busy, onPressed: _pay)
          : BusyButton(label: 'Check bill', busy: _busy, onPressed: _check),
      children: [
        TextField(
          controller: _reference,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))],
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 0.8),
          decoration: InputDecoration(labelText: widget.biller.referenceLabel),
          onChanged: (_) {
            if (_inquiry != null) setState(() => _inquiry = null);
          },
          onSubmitted: (_) => _check(),
        ),
        const SizedBox(height: 16),
        if (verified) ...[
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: SpCard(
              key: ValueKey(i.id),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Row(children: [
                  Icon(Icons.verified_rounded, color: SpColors.positive, size: 18),
                  SizedBox(width: 6),
                  Text('Verified with the biller', style: TextStyle(fontWeight: FontWeight.w700, color: SpColors.positive, fontSize: 13)),
                ]),
                const SizedBox(height: 10),
                if (i.beneficiaryName != null) DetailRow(label: 'Account name', value: i.beneficiaryName!, bold: true),
                DetailRow(label: widget.biller.referenceLabel, value: i.reference, mono: true),
                if (i.description != null) DetailRow(label: 'For', value: i.description!),
                if (i.fixedAmount) DetailRow(label: 'Amount due', value: i.amount!.formatted, bold: true),
                if (i.validUntil != null) DetailRow(label: 'Pay before', value: formatDateTime(i.validUntil!.toLocal())),
              ]),
            ),
          ),
          if (!i.fixedAmount) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Amount (TZS)',
                helperText:
                    i.minAmount != null && i.maxAmount != null ? 'From ${i.minAmount!.formatted} to ${i.maxAmount!.formatted}' : null,
              ),
            ),
          ],
          const SizedBox(height: 6),
          CheckboxListTile(
            value: _save,
            onChanged: (v) => setState(() => _save = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Save this bill for next time', style: TextStyle(fontSize: 14)),
          ),
        ] else
          const InfoNotice(
            icon: Icons.search_rounded,
            tone: PillTone.neutral,
            text: 'We look the number up with the biller first. You will see the account name and amount before anything is paid.',
          ),
        InlineError(_error),
      ],
    );
  }
}
