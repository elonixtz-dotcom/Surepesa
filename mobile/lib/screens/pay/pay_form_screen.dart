import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/funds.dart';
import '../../state/networks.dart';
import '../../state/payment_models.dart';
import '../../widgets/common.dart';
import '../../widgets/contacts_access.dart';
import '../../widgets/keypad.dart';
import '../../widgets/step_flow.dart';
import '../linked_accounts_screen.dart';
import '../pushbill/create_pushbill_screen.dart';
import 'pay_widgets.dart';
import 'confirm_screen.dart';
import 'scan_qr_screen.dart';

void openPayFlow(BuildContext context, PayFlow flow) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PayFormScreen(flow: flow)));
}

/// A payment, one question at a time, the way USSD feels: who, then how much, then review.
/// Between steps a short visible check runs (the number, then the quote), so the customer
/// sees the money is being handled with care. Back goes to the previous step.
class PayFormScreen extends StatefulWidget {
  const PayFormScreen({
    super.key,
    required this.flow,
    this.initialTarget,
    this.qrToken,
    this.initialRecipientPhone,
    this.initialRecipientName,
    this.network,
  });

  final PayFlow flow;

  /// Filled in from a scanned code: a phone number (+255...) or a merchant code.
  final String? initialTarget;

  /// From a scanned merchant code, so the payment is tied to that code.
  final String? qrToken;
  final String? initialRecipientPhone;
  final String? initialRecipientName;

  /// For mobile money: the network picked on the Send money screen. When null, it is read
  /// from the number's prefix.
  final MobileNetwork? network;

  @override
  State<PayFormScreen> createState() => _PayFormScreenState();
}

class _PayFormScreenState extends State<PayFormScreen> {
  static const _labels = ['Recipient', 'Amount', 'Review'];

  final _merchant = TextEditingController();
  String _phone = ''; // national digits, as typed
  String _amount = '';
  int _step = 0;
  bool _forward = true;
  String? _error;
  bool _phoneLocked = false;

  /// The account holder for the number or code typed, looked up as soon as it is complete.
  RecipientName? _holder;
  String? _holderFor;
  bool _lookingUp = false;

  List<PaymentMethod>? _methods;
  String? _methodId;
  bool _loadingMethods = false;

  PayFlow get flow => widget.flow;

  @override
  void initState() {
    super.initState();
    final target = widget.initialTarget;
    if (target != null) {
      if (flow.usesPhone) {
        _phone = target.replaceFirst(RegExp(r'^\+255'), '');
      } else {
        _merchant.text = target;
      }
    }
    if (flow == PayFlow.send && widget.initialRecipientPhone != null) {
      final phone = toE164(widget.initialRecipientPhone!);
      if (isTzMobile(phone)) {
        _phone = phone.substring(4);
        _phoneLocked = true;
      }
    }
    // A scanned code or a Circle member already answers "who": start at the amount.
    if (target != null || _phoneLocked) _step = 1;
    if (flow.usesLinkedAccount) _loadMethods();
    if (_step == 1 && (flow.usesPhone || flow == PayFlow.merchant)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _lookup().catchError((Object _) => const RecipientName()));
    }
  }

  /// What the lookup is for: the number (and network) or merchant code as typed now.
  String get _lookupKey => flow == PayFlow.merchant ? _merchant.text.trim().toUpperCase() : '$_e164|${_network?.id}';

  bool get _canLookup => switch (flow) {
        PayFlow.send => isTzMobile(_e164),
        PayFlow.mobileSend => isTzMobile(_e164) && _network != null && _recipientProblem() == null,
        PayFlow.merchant => _merchant.text.trim().length >= 3,
        _ => false,
      };

  /// Asks the server whose number (or merchant code) this is. Cached per number.
  Future<RecipientName> _lookup() async {
    final key = _lookupKey;
    if (_holder != null && _holderFor == key) return _holder!;
    final result = await AppScope.read(context).payments.recipient(_request());
    if (mounted && _lookupKey == key) {
      setState(() {
        _holder = result;
        _holderFor = key;
      });
    }
    return result;
  }

  /// Runs the lookup in the background once the number is complete, like a bank app.
  Future<void> _autoLookup() async {
    if (!flow.usesPhone || !_canLookup) return;
    final key = _lookupKey;
    setState(() => _lookingUp = true);
    try {
      await _lookup();
    } catch (e) {
      if (mounted && _lookupKey == key) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
  }

  void _numberChanged() {
    if (_holderFor != _lookupKey) _holder = null;
    if (_holder == null && _canLookup) Future.microtask(_autoLookup);
  }

  @override
  void dispose() {
    _merchant.dispose();
    super.dispose();
  }

  Future<void> _loadMethods() async {
    _loadingMethods = true; // no setState: this also runs from initState
    try {
      final methods = await AppScope.read(context).payments.paymentMethods();
      if (!mounted) return;
      setState(() {
        _methods = methods.where((m) => m.status != 'DISABLED').toList();
        if (_methods!.every((m) => m.id != _methodId)) {
          _methodId = _methods!.isEmpty ? null : _methods!.firstWhere((m) => m.isDefault, orElse: () => _methods!.first).id;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingMethods = false);
    }
  }

  Future<void> _linkAccount() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LinkedAccountsScreen()));
    if (mounted) await _loadMethods();
  }

  String get _e164 => toE164(_phone);

  /// The network for this payment: the one picked, or the one the number belongs to.
  MobileNetwork? get _network => widget.network ?? (flow == PayFlow.mobileSend ? networkForPhone(_e164) : null);

  PaymentRequest _request() => switch (flow) {
        PayFlow.send => PaymentRequest(flow: flow, amount: _amount, recipientPhone: _e164),
        PayFlow.mobileSend => PaymentRequest(flow: flow, amount: _amount, recipientPhone: _e164, network: _network?.id),
        PayFlow.merchant => PaymentRequest(
            flow: flow,
            amount: _amount,
            merchantCode: _merchant.text.trim().toUpperCase(),
            // A scanned code only counts while the customer keeps the merchant it named.
            qrToken: _merchant.text.trim().toUpperCase() == widget.initialTarget?.toUpperCase() ? widget.qrToken : null,
          ),
        PayFlow.withdraw || PayFlow.deposit => PaymentRequest(flow: flow, amount: _amount, paymentMethodId: _methodId),
      };

  void _go(int step) => setState(() {
        _forward = step > _step;
        _step = step;
        _error = null;
      });

  /// What is wrong with the recipient, or null when it can go ahead.
  String? _recipientProblem() {
    switch (flow) {
      case PayFlow.send:
        return isTzMobile(_e164) ? null : 'Enter a valid Tanzanian mobile number';
      case PayFlow.mobileSend:
        if (!isTzMobile(_e164)) return 'Enter a valid Tanzanian mobile number';
        final owner = networkForPhone(_e164);
        if (owner == null) return 'We could not tell which network this number is on';
        final picked = widget.network;
        if (picked != null && picked.id != owner.id) {
          return 'This is a ${owner.name} number. Go back and pick ${owner.wallet}, or check the number.';
        }
        return null;
      case PayFlow.merchant:
        return _merchant.text.trim().length < 3 ? 'Enter the merchant code' : null;
      case PayFlow.withdraw:
      case PayFlow.deposit:
        return _methodId == null ? 'Link a mobile money account first' : null;
    }
  }

  Future<void> _submitRecipient() async {
    final problem = _recipientProblem();
    if (problem != null) {
      HapticFeedback.mediumImpact();
      setState(() => _error = problem);
      return;
    }
    final (title, subtitle) = switch (flow) {
      PayFlow.send => ('Checking number', 'Looking up the SurePesa account…'),
      PayFlow.mobileSend => ('Checking number', 'Confirming the ${_network?.wallet ?? 'mobile money'} number…'),
      PayFlow.merchant => ('Finding merchant', 'Checking the merchant code…'),
      _ => ('Checking account', 'Confirming your linked account…'),
    };
    try {
      await runStepProcess<RecipientName?>(
        context,
        title: title,
        subtitle: subtitle,
        icon: Icons.person_search_rounded,
        task: () async => _canLookup ? await _lookup() : null,
      );
      if (mounted) _go(1);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _submitAmount() async {
    final value = num.tryParse(_amount);
    if (value == null || value <= 0) {
      HapticFeedback.mediumImpact();
      setState(() => _error = 'Enter an amount greater than zero');
      return;
    }
    final request = _request();
    final wallet = AppScope.read(context).me?.walletIn('TZS');
    final short = flow == PayFlow.deposit ? null : shortfallMessage(wallet, _amount);
    // Not enough money: stop here rather than let the payment fail. A merchant payment can
    // still go as a PushBill, where someone else pays.
    if (short != null && !(flow == PayFlow.merchant && widget.qrToken == null)) {
      HapticFeedback.mediumImpact();
      setState(() => _error = short);
      return;
    }
    // Only ordinary merchant payments can switch to PushBill here. A scanned
    // checkout or signed QR must retain its original payment semantics.
    if (flow == PayFlow.merchant && widget.qrToken == null) {
      FocusScope.of(context).unfocus();
      final choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
            child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('How would you like to pay?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('Pay with Wallet'),
                subtitle: Text(short == null ? 'Use your own balance' : 'Not enough balance for this amount',
                    style: short == null ? null : const TextStyle(color: SpColors.negative, fontWeight: FontWeight.w600)),
                enabled: short == null,
                onTap: () => Navigator.pop(context, 'wallet')),
            ListTile(
                leading: const Icon(Icons.bolt_rounded, color: Color(0xFF3456BB)),
                title: const Text('PushBill'),
                subtitle: const Text('Ask someone else to pay'),
                onTap: () => Navigator.pop(context, 'pushbill')),
          ]),
        )),
      );
      if (!mounted) return;
      if (choice == 'pushbill') {
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CreatePushBillScreen(
                  initialDestinationKind: 'MERCHANT_CODE',
                  initialDestination: request.merchantCode,
                  initialAmount: request.amount,
                )));
        return;
      }
      if (choice != 'wallet') return;
    }
    try {
      final quote = await runStepProcess(
        context,
        title: 'Preparing your payment',
        subtitle: 'Verifying payment details and fees…',
        icon: Icons.bolt_rounded,
        task: () => AppScope.read(context).payments.quote(request),
      );
      if (!mounted) return;
      // The fee can tip it over: the quote says whether the balance covers amount plus fee.
      if (!quote.sufficientBalance && flow != PayFlow.deposit) {
        HapticFeedback.mediumImpact();
        setState(() => _error = 'Not enough balance for ${quote.total.formatted} including the fee. Add money or enter a smaller amount.');
        return;
      }
      setState(() => _step = 2);
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ConfirmScreen(request: request, quote: quote)));
      if (mounted) setState(() => _step = 1);
    } catch (e) {
      // RECIPIENT_NOT_FOUND, MERCHANT_NOT_FOUND, SELF_TRANSFER...: the server's words, on the step they belong to.
      if (!mounted) return;
      final text = e.toString();
      final aboutRecipient = RegExp('RECIPIENT|MERCHANT|SELF|ACCOUNT|recipient|merchant|account', caseSensitive: false).hasMatch(text) &&
          !RegExp('balance|limit|amount', caseSensitive: false).hasMatch(text);
      if (aboutRecipient && !_phoneLocked && widget.initialTarget == null) _go(0);
      setState(() => _error = text);
    }
  }

  void _digit(String d) {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      if (_step == 0) {
        if (_phone.length < 10) _phone += d;
        _numberChanged();
      } else if (_amount.length < 12 && !(_amount.isEmpty && d == '0')) {
        _amount += d;
      }
    });
  }

  void _backspace() => setState(() {
        _error = null;
        if (_step == 0) {
          if (_phone.isNotEmpty) _phone = _phone.substring(0, _phone.length - 1);
          _numberChanged();
        } else if (_amount.isNotEmpty) {
          _amount = _amount.substring(0, _amount.length - 1);
        }
      });

  void _clear() => setState(() {
        if (_step == 0) {
          _phone = '';
          _numberChanged();
        } else {
          _amount = '';
        }
      });

  bool get _keypadStep => _step == 1 || (_step == 0 && flow.usesPhone && !_phoneLocked);

  @override
  Widget build(BuildContext context) {
    final canGoBack = _step == 1 && widget.initialTarget == null && !_phoneLocked;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: StepProgress(current: _step, total: _labels.length, label: _labels[_step]),
        ),
        Expanded(
          child: StepSwitcher(
            step: _step,
            forward: _forward,
            child: KeyedSubtree(
              key: ValueKey(_step),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                children: [
                  if (_step == 0) ..._recipientStep() else ..._amountStep(),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: _error == null ? const SizedBox(width: double.infinity) : InlineError(_error),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_keypadStep)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: SpKeypad(
              onDigit: _digit,
              onBackspace: _backspace,
              onClear: _clear,
              extraKey: _step == 1 ? '000' : null,
              onExtra: _step == 1 ? () => ['0', '0', '0'].forEach(_digit) : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            onPressed: _step == 0 ? _submitRecipient : _submitAmount,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            child: Text(_step == 0 ? 'Continue' : 'Review payment'),
          ),
        ),
      ],
    );
    return PopScope(
      canPop: !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canGoBack) _go(0);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.network != null ? 'Send to ${widget.network!.wallet}' : flow.title)),
        extendBodyBehindAppBar: true,
        body: GradientBackground(
          child: SafeArea(
            child: _keypadStep
                ? KeypadKeys(onDigit: _digit, onBackspace: _backspace, onEnter: _step == 0 ? _submitRecipient : _submitAmount, child: body)
                : body,
          ),
        ),
      ),
    );
  }

  Widget _question(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(text, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.5)),
      );

  List<Widget> _recipientStep() {
    switch (flow) {
      case PayFlow.send:
      case PayFlow.mobileSend:
        final net = _network;
        return [
          _question(flow == PayFlow.send ? 'Who are you sending to?' : 'Which number gets the money?'),
          if (widget.initialRecipientName != null)
            InfoNotice(text: 'Selected Circle member: ${widget.initialRecipientName}. Check the registered name on the review.'),
          SpCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Row(children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                child: net != null
                    ? NetworkBadge(key: ValueKey(net.id), network: net, size: 40)
                    : const SizedBox(
                        key: ValueKey('none'), width: 40, height: 40, child: Icon(Icons.phone_iphone_rounded, color: SpColors.inkMuted)),
              ),
              const SizedBox(width: 12),
              const Text('+255', style: TextStyle(fontWeight: FontWeight.w700, color: SpColors.ink2, fontSize: 18)),
              const SizedBox(width: 10),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _phone.isEmpty ? '712 345 678' : _groupPhone(_phone),
                    maxLines: 1,
                    style: moneyStyle(size: 24, color: _phone.isEmpty ? SpColors.inkMuted.withValues(alpha: 0.5) : SpColors.ink),
                  ),
                ),
              ),
              if (flow == PayFlow.send)
                IconButton(
                  tooltip: 'Scan a QR code',
                  icon: const Icon(Icons.qr_code_scanner_rounded, color: SpColors.teal),
                  onPressed: () => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const ScanQrScreen())),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              flow == PayFlow.send
                  ? 'The SurePesa number of the person you are paying'
                  : net != null
                      ? 'Sending to ${net.wallet} on ${net.name}'
                      : 'Any Vodacom, Yas, Airtel or Halotel number',
              style: const TextStyle(fontSize: 12.5, color: SpColors.inkMuted),
            ),
          ),
          if (!_phoneLocked)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _fromContacts,
                icon: const Icon(Icons.contact_page_rounded, color: SpColors.positive),
                label: const Text('Choose from phone contacts', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          const SizedBox(height: 6),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(a), child: c),
            ),
            child: _holderCard(),
          ),
        ];
      case PayFlow.merchant:
        return [
          _question('Which merchant are you paying?'),
          TextField(
            controller: _merchant,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [LengthLimitingTextInputFormatter(20)],
            onSubmitted: (_) => _submitRecipient(),
            decoration: InputDecoration(
              hintText: 'e.g. SP123456',
              prefixIcon: const Icon(Icons.storefront_rounded),
              suffixIcon: IconButton(
                tooltip: 'Scan a QR code',
                icon: const Icon(Icons.qr_code_scanner_rounded, color: SpColors.teal),
                onPressed: () => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const ScanQrScreen())),
              ),
            ),
          ),
        ];
      case PayFlow.withdraw:
      case PayFlow.deposit:
        return [
          _question(flow == PayFlow.withdraw ? 'Where should the money go?' : 'Where is the money coming from?'),
          if (_loadingMethods && _methods == null)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
          else if (_methods?.isEmpty ?? true)
            SpCard(
              onTap: _linkAccount,
              child: const Row(children: [
                Icon(Icons.add_link_rounded, color: SpColors.teal),
                SizedBox(width: 12),
                Expanded(child: Text('Link a mobile money account', style: TextStyle(fontWeight: FontWeight.w700))),
                Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
              ]),
            )
          else ...[
            for (final m in _methods!)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SpCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  onTap: () => setState(() => _methodId = m.id),
                  child: Row(children: [
                    Icon(m.id == _methodId ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: SpColors.teal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(m.providerName, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text([m.accountName, m.maskedNumber].whereType<String>().join(' · ')),
                      ),
                    ),
                  ]),
                ),
              ),
            TextButton.icon(onPressed: _linkAccount, icon: const Icon(Icons.add_rounded), label: const Text('Link another account')),
          ],
        ];
    }
  }

  List<Widget> _amountStep() {
    final wallet = AppScope.of(context).me?.walletIn('TZS');
    final who = switch (flow) {
      PayFlow.send || PayFlow.mobileSend => '+255 ${_groupPhone(_phone)}',
      PayFlow.merchant => _merchant.text.trim().toUpperCase(),
      _ => null,
    };
    return [
      _question('How much?'),
      if (who != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(children: [
            if (_network != null) ...[NetworkBadge(network: _network!, size: 30), const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (_holder?.name != null)
                  Row(children: [
                    Flexible(
                      child: Text(_holder!.name!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: SpColors.ink, fontSize: 15)),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.verified_rounded, size: 16, color: SpColors.positive),
                  ]),
                Text('To $who',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, color: SpColors.ink2, fontSize: 12.5)),
              ]),
            ),
          ]),
        ),
      Center(child: StepAmount(digits: _amount)),
      const SizedBox(height: 6),
      if (wallet != null && flow != PayFlow.deposit)
        Center(
          child: walletCovers(wallet, _amount)
              ? Text('Available ${formatMoney(wallet.balance, wallet.currency)}',
                  style: const TextStyle(color: SpColors.inkMuted, fontWeight: FontWeight.w600, fontSize: 12.5))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.error_outline_rounded, size: 15, color: SpColors.negative),
                  const SizedBox(width: 5),
                  Text('More than your balance of ${formatMoney(wallet.balance, wallet.currency)}',
                      style: const TextStyle(color: SpColors.negative, fontWeight: FontWeight.w700, fontSize: 12.5)),
                ]),
        ),
      const SizedBox(height: 12),
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        for (final q in const ['5000', '10000', '25000', '50000'])
          ActionChip(label: Text(splitAmount(q).whole), onPressed: () => setState(() => (_amount = q, _error = null))),
      ]),
    ];
  }

  Future<void> _fromContacts() async {
    final choice = await chooseFromContacts(context);
    if (choice == null || !mounted) return;
    setState(() {
      _phone = choice.phone.substring(4);
      _error = _recipientProblem();
      _numberChanged();
    });
  }

  /// Under the number: a spinner while we ask, then the registered name with a tick.
  Widget _holderCard() {
    if (_lookingUp) {
      return const Row(key: ValueKey('looking'), children: [
        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        SizedBox(width: 10),
        Text('Finding the account holder…', style: TextStyle(color: SpColors.inkMuted, fontWeight: FontWeight.w600)),
      ]);
    }
    final name = _holderFor == _lookupKey ? _holder?.name : null;
    if (name == null) return const SizedBox(key: ValueKey('none'), width: double.infinity);
    return SpCard(
      key: ValueKey(name),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: SpColors.positive.withValues(alpha: 0.14),
          child: Text(_initials(name), style: const TextStyle(fontWeight: FontWeight.w800, color: SpColors.positive)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: 0.2)),
            Text(flow == PayFlow.send ? 'Registered SurePesa account' : 'Registered with ${_network?.wallet ?? 'the network'}',
                style: const TextStyle(fontSize: 12, color: SpColors.inkMuted)),
          ]),
        ),
        const Icon(Icons.verified_rounded, color: SpColors.positive),
      ]),
    );
  }

  static String _initials(String name) =>
      name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join().toUpperCase();

  static String _groupPhone(String d) {
    final s = d.startsWith('0') ? d.substring(1) : d;
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i == 3 || i == 6) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
  }
}
