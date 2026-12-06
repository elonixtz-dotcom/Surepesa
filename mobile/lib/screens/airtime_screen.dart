import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../services/payments_api.dart';
import '../state/app_state.dart';
import '../state/funds.dart';
import '../widgets/common.dart';
import 'pay/pay_widgets.dart';
import 'pay/pin_sheet.dart';
import 'pay/receipt_screen.dart';

class AirtimeScreen extends StatefulWidget {
  const AirtimeScreen({super.key});
  @override
  State<AirtimeScreen> createState() => _AirtimeScreenState();
}

class _AirtimeScreenState extends State<AirtimeScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _amount = TextEditingController();
  bool _busy = false;
  String? _operator;
  String? _error;
  String _attemptKey = newIdempotencyKey();

  @override
  void dispose() {
    _phone.dispose();
    _amount.dispose();
    super.dispose();
  }

  /// Stops a purchase the wallet can't cover before it is attempted.
  bool _enoughBalance() {
    final short = shortfallMessage(AppScope.read(context).me?.walletIn('TZS'), _amount.text.trim());
    if (short == null) return true;
    HapticFeedback.mediumImpact();
    setState(() => _error = short);
    return false;
  }

  Future<void> _review() async {
    setState(() => _error = null);
    if (!_form.currentState!.validate() || !_enoughBalance()) return;
    setState(() => _busy = true);
    try {
      final name = await AppScope.read(context).payments.airtimeOperator(toE164(_phone.text));
      if (mounted) setState(() => _operator = name);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (!_form.currentState!.validate() || !_enoughBalance()) return;
    final app = AppScope.read(context);
    final amount = _amount.text.trim();
    final phone = toE164(_phone.text);
    final result = await showPinSheet(
      context,
      summary: 'Buy TZS $amount of airtime for $phone${_operator == null ? '' : ' ($_operator)'}',
      submit: (pin) => app.payments.buyAirtime(phone: phone, amount: amount, pin: pin, idempotencyKey: _attemptKey),
    );
    if (!mounted || result == null) return;
    await app.paymentMade();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => ReceiptScreen(receipt: result)),
      (route) => route.isFirst,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallet = AppScope.of(context).me?.walletIn('TZS');
    return PayScaffold(
      title: 'Buy Airtime',
      bottom: BusyButton(
          label: _operator == null ? 'Check number' : 'Buy with PIN', busy: _busy, onPressed: _operator == null ? _review : _confirm),
      children: [
        if (wallet != null)
          Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text('Available balance  ${formatMoney(wallet.balance, wallet.currency)}',
                  style: const TextStyle(color: SpColors.ink2, fontWeight: FontWeight.w600, fontSize: 13))),
        const InfoNotice(
            icon: Icons.verified_user_outlined,
            tone: PillTone.info,
            text: 'Check the number and network before confirming. Your wallet is charged once and you receive a transaction receipt.'),
        const SizedBox(height: 18),
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Recipient phone number', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 7),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
              onChanged: (_) => setState(() {
                _operator = null;
                _attemptKey = newIdempotencyKey();
              }),
              decoration: const InputDecoration(
                  hintText: '712 345 678',
                  prefixIcon: Padding(padding: EdgeInsets.only(left: 16, right: 8), child: Center(widthFactor: 1, child: Text('+255')))),
              validator: (value) => isTzMobile(toE164(value ?? '')) ? null : 'Enter a valid Tanzanian mobile number',
            ),
            const SizedBox(height: 16),
            const Text('Amount (TZS)', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 7),
            TextFormField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                TextInputFormatter.withFunction((old, next) => RegExp(r'^\d{0,15}(\.\d{0,2})?$').hasMatch(next.text) ? next : old)
              ],
              onChanged: (_) => setState(() => _attemptKey = newIdempotencyKey()),
              decoration: const InputDecoration(hintText: '0', prefixText: 'TZS  '),
              validator: (value) => (num.tryParse(value?.trim() ?? '') ?? 0) > 0 ? null : 'Enter an amount greater than zero',
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final amount in const ['1000', '2000', '5000', '10000'])
                ActionChip(label: Text(splitAmount(amount).whole), onPressed: () => setState(() => _amount.text = amount))
            ]),
            if (_operator != null) ...[
              const SizedBox(height: 16),
              SpCard(
                  child: Row(children: [
                const Icon(Icons.sim_card_rounded, color: SpColors.teal),
                const SizedBox(width: 10),
                Expanded(child: Text(_operator!, style: const TextStyle(fontWeight: FontWeight.w700))),
                const Icon(Icons.check_circle_rounded, color: SpColors.teal)
              ])),
            ],
            InlineError(_error),
          ]),
        ),
      ],
    );
  }
}
