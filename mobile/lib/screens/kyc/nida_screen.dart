import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';
import 'selfie_screen.dart';

/// Step 1: names, date of birth and the 20-digit NIDA number, checked with the registry.
class NidaScreen extends StatefulWidget {
  const NidaScreen({super.key});

  @override
  State<NidaScreen> createState() => _NidaScreenState();
}

class _NidaScreenState extends State<NidaScreen> {
  final _form = GlobalKey<FormState>();
  final _first = TextEditingController();
  final _middle = TextEditingController();
  final _last = TextEditingController();
  final _nin = TextEditingController();
  DateTime? _dob;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final me = AppScope.read(context).me;
    _first.text = me?.firstName ?? '';
    _last.text = me?.lastName ?? '';
  }

  @override
  void dispose() {
    for (final c in [_first, _middle, _last, _nin]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _ninDigits => _nin.text.replaceAll(RegExp(r'\D'), '');

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob ?? DateTime(now.year - 25),
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year - 18, now.month, now.day),
      helpText: 'Date of birth (as on your ID)',
    );
    if (picked != null) setState(() => _dob = picked);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_dob == null) {
      setState(() => _error = 'Choose your date of birth');
      return;
    }
    setState(() => (_busy = true, _error = null));
    try {
      final result = await AppScope.read(context).kyc.verifyNida(
            firstName: _first.text.trim(),
            middleName: _middle.text.trim(),
            lastName: _last.text.trim(),
            dateOfBirth: _dob!,
            nin: _ninDigits,
          );
      if (!mounted) return;
      if (!result.selfieRequired) {
        setState(() => _error = result.message);
        return;
      }
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => SelfieScreen(submissionId: result.submissionId, attemptsLeft: 3, intro: result.message),
      ));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PayScaffold(
      title: 'NIDA number',
      bottom: BusyButton(label: 'Check with NIDA', busy: _busy, onPressed: _submit),
      children: [
        const Text('Step 2 of 3', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: SpColors.teal, letterSpacing: 0.4)),
        const SizedBox(height: 6),
        const Text('Your details, exactly as on your ID card',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.2)),
        const SizedBox(height: 18),
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextFormField(
              controller: _first,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'First name'),
              validator: (v) => (v == null || v.trim().length < 2) ? 'Enter your first name' : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _middle,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Middle name (optional)'),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _last,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Surname'),
              validator: (v) => (v == null || v.trim().length < 2) ? 'Enter your surname' : null,
            ),
            const SizedBox(height: 14),
            InkWell(
              onTap: _busy ? null : _pickDob,
              borderRadius: BorderRadius.circular(SpRadii.control),
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Date of birth', suffixIcon: Icon(Icons.calendar_today_rounded, size: 18)),
                child: Text(
                  _dob == null ? 'Choose' : DateFormat('d MMMM yyyy').format(_dob!),
                  style: TextStyle(color: _dob == null ? SpColors.inkMuted : SpColors.ink, fontSize: 16),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nin,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(20), _NinFormatter()],
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], letterSpacing: 0.6, fontSize: 17),
              decoration: const InputDecoration(
                labelText: 'NIDA number (NIN)',
                hintText: 'YYYYMMDD-XXXXX-XXXXX-XX',
                helperText: '20 digits on the front of your NIDA card',
              ),
              validator: (_) => _ninDigits.length != 20 ? 'Enter all 20 digits' : null,
            ),
          ]),
        ),
        const SizedBox(height: 16),
        const InfoNotice(
          icon: Icons.verified_user_outlined,
          tone: PillTone.neutral,
          text: 'We ask NIDA only whether these details match. You can check up to 3 numbers a day.',
        ),
        InlineError(_error),
      ],
    );
  }
}

/// Shows the NIN as 8-5-5-2 groups while the controller keeps digits plus dashes.
class _NinFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i == 8 || i == 13 || i == 18) b.write('-');
      b.write(digits[i]);
    }
    final text = b.toString();
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
