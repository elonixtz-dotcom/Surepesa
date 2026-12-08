import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../../widgets/contacts_access.dart';
import 'rotation_screen.dart' show shortDate;

/// The organiser sets up rotating savings: who takes part, how much each pays, how often, and
/// the payout order ("leo inaanza kwangu, inafuata…"). Everyone in the order then agrees in the
/// app before the first round opens.
class RotationSetupScreen extends StatefulWidget {
  const RotationSetupScreen({super.key, required this.circle});

  final CircleDetail circle;

  @override
  State<RotationSetupScreen> createState() => _RotationSetupScreenState();
}

class _RotationSetupScreenState extends State<RotationSetupScreen> {
  final _amount = TextEditingController();
  String _frequency = 'MONTHLY';
  DateTime _start = DateTime.now();
  late List<CircleMemberView> _order;
  final Set<String> _out = {};
  final List<String> _invited = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final me = AppScope.read(context).me?.id;
    // The organiser first by default; they can drag anyone to the top.
    _order = [...widget.circle.members]..sort((a, b) => (a.userId == me ? 0 : 1) - (b.userId == me ? 0 : 1));
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  List<CircleMemberView> get _taking => _order.where((m) => !_out.contains(m.userId)).toList();

  String? get _amountMinor {
    final digits = _amount.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty || int.parse(digits) <= 0) return null;
    return '${int.parse(digits)}00';
  }

  String _name(CircleMemberView m) => m.userId == AppScope.read(context).me?.id ? 'You' : m.name ?? m.phone ?? 'Member';

  Future<void> _addFromContacts() async {
    final picked = await chooseFromContacts(context);
    if (picked == null || !mounted) return;
    try {
      await AppScope.read(context).circles.invite(widget.circle.summary.id, picked.phone);
      if (!mounted) return;
      setState(() => _invited.add(picked.name));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Invited ${picked.name}. They join the order once they accept the invite.'),
        persist: false, // an action would otherwise keep it up and queue errors behind it
        action: SnackBarAction(label: 'Add another', onPressed: _addFromContacts),
      ));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'First round due',
    );
    if (d != null) setState(() => _start = d);
  }

  Future<void> _create() async {
    final amount = _amountMinor;
    final taking = _taking;
    if (amount == null || taking.length < 2) {
      showError(context, amount == null ? 'Enter how much each member pays per round' : 'Choose at least two members');
      return;
    }
    setState(() => _busy = true);
    try {
      final created = await AppScope.read(context).circles.createRotation(
            widget.circle.summary.id,
            contributionMinor: amount,
            frequency: _frequency,
            startDate: '${_start.year}-${'${_start.month}'.padLeft(2, '0')}-${'${_start.day}'.padLeft(2, '0')}',
            order: taking.map((m) => m.userId).toList(),
          );
      if (mounted) Navigator.of(context).pop(created['id'] as String?);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = widget.circle.summary.currencyCode;
    final taking = _taking;
    final amount = _amountMinor;
    final pot = amount == null ? null : (BigInt.parse(amount) * BigInt.from(taking.length)).toString();
    final per = _frequency == 'WEEKLY' ? 'week' : 'month';
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: const Text('New rotation')),
      body: GradientBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
            children: [
              const Text('Save together, take turns', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SpColors.ink)),
              const SizedBox(height: 4),
              const Text(
                'Everyone pays the same amount each round. The whole pot goes to one member per round, in the order you set.',
                style: TextStyle(color: SpColors.inkMuted, fontSize: 13),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: 'Each member pays', prefixText: '$currency ', hintText: '50,000'),
              ),
              const SizedBox(height: 14),
              Row(children: [
                for (final (value, label) in const [('WEEKLY', 'Every week'), ('MONTHLY', 'Every month')]) ...[
                  ChoiceChip(
                    label: Text(label),
                    selected: _frequency == value,
                    selectedColor: SpColors.mint,
                    onSelected: (_) => setState(() => _frequency = value),
                  ),
                  const SizedBox(width: 8),
                ],
              ]),
              const SizedBox(height: 10),
              SpCard(
                onTap: _pickDate,
                child: Row(children: [
                  const Icon(Icons.event_rounded, color: SpColors.teal),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('First round due')),
                  Text('${shortDate(_start)} ${_start.year}', style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(height: 22),
              Row(children: [
                const Expanded(child: SectionHeader(title: 'Payout order')),
                TextButton.icon(
                  onPressed: _addFromContacts,
                  icon: const Icon(Icons.contacts_rounded, size: 18),
                  label: const Text('From contacts'),
                ),
              ]),
              const Text('Drag to set who receives first. Untick anyone not taking part.',
                  style: TextStyle(color: SpColors.inkMuted, fontSize: 12)),
              const SizedBox(height: 8),
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: (from, to) => setState(() => _order.insert(to, _order.removeAt(from))),
                children: [
                  for (final (i, m) in _order.indexed)
                    Padding(
                      key: ValueKey(m.userId),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SpCard(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(children: [
                          Checkbox(
                            value: !_out.contains(m.userId),
                            onChanged: (v) => setState(() => v == true ? _out.remove(m.userId) : _out.add(m.userId)),
                          ),
                          InitialsAvatar(name: _name(m), size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(_name(m), style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(
                                _out.contains(m.userId)
                                    ? 'Not taking part'
                                    : 'Receives in round ${taking.indexWhere((t) => t.userId == m.userId) + 1}',
                                style: const TextStyle(color: SpColors.inkMuted, fontSize: 12),
                              ),
                            ]),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator_rounded)),
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
              if (_invited.isNotEmpty || widget.circle.pendingInvitations.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: InfoNotice(
                    icon: Icons.mark_email_unread_outlined,
                    text: 'Invited and not joined yet: '
                        '${[..._invited, ...widget.circle.pendingInvitations.map((i) => i.inviteePhone ?? 'Invitee')].join(', ')}. '
                        'Start once they have joined, so they are in the order.',
                  ),
                ),
              const SizedBox(height: 16),
              if (pot != null && taking.length >= 2)
                SpCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Each $per, ${taking.length} members pay ${formatMinorUnits(amount, currency)}',
                        style: const TextStyle(color: SpColors.ink2)),
                    const SizedBox(height: 4),
                    Text('${formatMinorUnits(pot, currency)} to one member per round',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: SpColors.ink)),
                    const SizedBox(height: 4),
                    Text('${taking.length} rounds. Each member pays ${taking.length} times and receives once.',
                        style: const TextStyle(color: SpColors.inkMuted, fontSize: 12)),
                  ]),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _create,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: Text(_busy ? 'Sending…' : 'Ask members to agree'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Nothing is collected until every member in the order agrees. Nobody can take money out of the pot: '
                'it goes automatically to whoever’s turn it is once everyone has paid.',
                textAlign: TextAlign.center,
                style: TextStyle(color: SpColors.inkMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
