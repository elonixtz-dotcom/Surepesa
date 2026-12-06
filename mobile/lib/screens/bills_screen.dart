import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../state/app_state.dart';
import '../state/bill_models.dart';
import '../widgets/common.dart';
import 'bills/bill_pay_screen.dart';
import 'pay/pay_widgets.dart';

/// Pay Bills: saved bills first, then the live biller catalogue grouped by category.
/// Every payment starts with a lookup, so the customer sees who they are paying before the PIN.
class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key});

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  List<Biller>? _billers;
  List<SavedBill> _saved = const [];
  Object? _error;

  static const _groups = {
    'ELECTRICITY': ('Electricity', Icons.bolt_rounded),
    'WATER': ('Water', Icons.water_drop_rounded),
    'TV': ('TV & internet', Icons.live_tv_rounded),
    'GOVERNMENT': ('Government', Icons.account_balance_rounded),
    'SCHOOL': ('Schools & fees', Icons.school_rounded),
    'OTHER': ('Other', Icons.receipt_long_rounded),
  };

  static IconData iconFor(String category) => (_groups[category] ?? _groups['OTHER']!).$2;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bills = AppScope.read(context).bills;
    try {
      final (billers, saved) = await (bills.billers(), bills.saved()).wait;
      if (mounted) setState(() => (_billers = billers, _saved = saved, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Biller biller, {String? reference}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BillPayScreen(biller: biller, reference: reference)));
    if (mounted) _load();
  }

  Future<void> _remove(SavedBill s) async {
    try {
      await AppScope.read(context).bills.deleteSaved(s.id);
      if (mounted) setState(() => _saved = _saved.where((x) => x.id != s.id).toList());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final billers = _billers;
    final grouped = <String, List<Biller>>{};
    for (final b in billers ?? const <Biller>[]) {
      grouped.putIfAbsent(_groups.containsKey(b.category) ? b.category : 'OTHER', () => []).add(b);
    }
    return PayScaffold(
      title: 'Pay Bills',
      children: [
        if (_error != null && billers == null) ...[
          InfoNotice(tone: PillTone.negative, text: _error.toString()),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('Try again')),
        ] else if (billers == null)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
        else ...[
          const InfoNotice(
            icon: Icons.verified_outlined,
            tone: PillTone.neutral,
            text: 'We check every number with the biller first, so you see the name on the account before you pay. '
                'Tokens and receipts stay in your activity, never only by SMS.',
          ),
          if (_saved.isNotEmpty) ...[
            const SizedBox(height: 18),
            const SectionHeader(title: 'Saved bills', caps: true),
            const SizedBox(height: 8),
            SpCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (var i = 0; i < _saved.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 64),
                  ListTile(
                    onTap: () => _open(_saved[i].biller, reference: _saved[i].reference),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    leading: IconChip(icon: iconFor(_saved[i].biller.category)),
                    title: Text(_saved[i].nickname ?? _saved[i].biller.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    subtitle: Text(
                      '${_saved[i].biller.name} · ${_saved[i].reference}'
                      '${_saved[i].reminderDay != null ? ' · reminder on day ${_saved[i].reminderDay}' : ''}',
                      style: const TextStyle(fontSize: 12, color: SpColors.inkMuted),
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => _remove(_saved[i]),
                    ),
                  ),
                ],
              ]),
            ),
          ],
          const SizedBox(height: 18),
          // Categories in a fixed, useful order (electricity first). While every category has
          // a single biller, one list reads better than a header per biller.
          for (final (title, rows) in [
            if (grouped.values.every((l) => l.length <= 1))
              ('Billers', [for (final c in _groups.keys) ...?grouped[c]])
            else
              for (final c in _groups.keys)
                if (grouped[c] != null) (_groups[c]!.$1, grouped[c]!),
          ]) ...[
            SectionHeader(title: title, caps: true),
            const SizedBox(height: 8),
            SpCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 64),
                  ListTile(
                    onTap: () => _open(rows[i]),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    leading: IconChip(icon: iconFor(rows[i].category)),
                    title: Text(rows[i].name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    subtitle: Text(
                        '${(_groups[rows[i].category] ?? _groups['OTHER']!).$1} · ${rows[i].referenceLabel.toLowerCase()}',
                        style: const TextStyle(fontSize: 12, color: SpColors.inkMuted)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: 18),
          ],
        ],
      ],
    );
  }
}
