import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../state/app_state.dart';
import '../../state/circle_models.dart';
import '../../widgets/common.dart';
import '../pay/pay_widgets.dart';

class GoalPlannerScreen extends StatefulWidget {
  const GoalPlannerScreen({super.key, required this.circle});
  final CircleDetail circle;

  @override
  State<GoalPlannerScreen> createState() => _GoalPlannerScreenState();
}

class _GoalPlannerScreenState extends State<GoalPlannerScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _target = TextEditingController();
  int _months = 4;
  String _model = 'EQUAL';
  String _policy = 'MAJORITY_APPROVAL';
  final Map<String, TextEditingController> _custom = {};
  final Set<String> _approvers = {};
  bool _busy = false;

  int get _members => widget.circle.members.length;

  @override
  void initState() {
    super.initState();
    for (final member in widget.circle.members) {
      _custom[member.userId] = TextEditingController(text: '0');
    }
  }

  BigInt? get _minor {
    final value = toMinorUnitsString(_target.text);
    if (value == null || value.length > 18) return null;
    final amount = BigInt.parse(value);
    return amount % BigInt.from(100) == BigInt.zero ? amount : null;
  }

  BigInt? _customMinor(String raw) {
    final value = raw.trim();
    if (!RegExp(r'^\d{1,16}$').hasMatch(value)) return null;
    return BigInt.parse(value) * BigInt.from(100);
  }

  BigInt? get _monthly {
    final target = _minor;
    if (target == null || _members == 0) return null;
    final divisor = BigInt.from(_members * _months * 100);
    return ((target + divisor - BigInt.one) ~/ divisor) * BigInt.from(100);
  }

  Map<String, BigInt>? get _allocations {
    if (_model == 'GROUP_LUMP_SUM') return {};
    if (_model == 'EQUAL') {
      final monthly = _monthly;
      if (monthly == null) return null;
      return {for (final member in widget.circle.members) member.userId: monthly};
    }
    final amounts = <String, BigInt>{};
    for (final entry in _custom.entries) {
      final amount = _customMinor(entry.value.text);
      if (amount == null) return null;
      amounts[entry.key] = amount;
    }
    return amounts;
  }

  BigInt? get _planned {
    if (_model == 'GROUP_LUMP_SUM') return _minor;
    final allocations = _allocations;
    if (allocations == null) return null;
    return allocations.values.fold(BigInt.zero, (sum, amount) => sum + amount) * BigInt.from(_months);
  }

  DateTime _dueDate() {
    final now = DateTime.now();
    final month = DateTime(now.year, now.month + _months, 1);
    final last = DateTime(month.year, month.month + 1, 0).day;
    return DateTime(month.year, month.month, now.day > last ? last : now.day);
  }

  String _dateString(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _money(BigInt amount) => formatMinorUnits(amount.toString(), 'TZS');

  String get _modelLabel => switch (_model) {
    'CUSTOM' => 'Customized monthly commitments',
    'GROUP_LUMP_SUM' => 'Collective lump sum',
    _ => 'Equal monthly commitments',
  };

  String get _rules => switch (_policy) {
    'INDIVIDUAL_ALLOCATION' => 'Members may release only their own confirmed allocation to their own wallet.',
    'JOINT_APPROVAL' => 'Every designated approver other than the requester must approve a release.',
    'DIRECT_PAYMENT' => 'Funds go directly to a verified merchant after the required majority approval.',
    _ => 'A strict majority of active members must agree, counting the requester as one vote.',
  };

  @override
  void dispose() {
    _title.dispose();
    _target.dispose();
    for (final controller in _custom.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy || !_form.currentState!.validate()) return;
    final target = _minor;
    final allocations = _allocations;
    final planned = _planned;
    if (target == null || allocations == null || planned == null || _members == 0) return;
    if (planned < target) {
      showError(context, 'The proposed commitments must cover the goal target.');
      return;
    }
    if (_policy == 'JOINT_APPROVAL' && _approvers.length < 2) {
      showError(context, 'Select at least two designated approvers.');
      return;
    }

    final monthly = _monthly;
    final model = _model;
    final periods = model == 'GROUP_LUMP_SUM' ? 1 : _months;
    final review = model == 'GROUP_LUMP_SUM'
        ? 'Collective target: ${_money(target)}. No fixed individual amount.'
        : widget.circle.members
            .map((member) => "${member.name ?? 'Circle member'}: ${_money(allocations[member.userId]!)} per month")
            .join('\n');
    final title = _title.text.trim();
    final policy = _policy;
    final rules = _rules;
    final due = _dateString(_dueDate());
    final approvers = _approvers.toList();
    final api = AppScope.read(context).circles;

    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Review and accept goal rules'),
          content: SingleChildScrollView(
            child: Text(
              '$title\nTarget: ${formatMinorUnits(target.toString(), 'TZS')}\n'
              '$_modelLabel\n$review\nPlanned total: ${_money(planned)}\\n'
              'Due date: $due\n\n$rules\n\n'
              'Creating this goal accepts these rules for you. Other members must accept before contributing. '
              'This is simulated money; contributions are not automatic debits.',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Edit')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept and create')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await api.createFundedGoal(
        widget.circle.summary.id,
        title: title,
        targetAmountMinor: target.toString(),
        dueDate: due,
        expectedPerMemberMinor: model == 'EQUAL' ? monthly!.toString() : null,
        contributionModel: model,
        planPeriods: periods,
        commitments: allocations.entries
            .map((entry) => {'userId': entry.key, 'amount': entry.value.toString()})
            .toList(),
        releasePolicy: policy,
        approverUserIds: policy == 'JOINT_APPROVAL' ? approvers : [],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monthly = _monthly;
    final total = _planned;
    final target = _minor;
    return PayScaffold(
      title: 'Create a funded goal',
      bottom: BusyButton(label: 'Review goal and rules', busy: _busy, onPressed: _create),
      children: [
        const InfoNotice(
          text: 'Choose a contribution plan. Commitments are not automatic debits. Every payment requires authorization. All funds are simulated.',
        ),
        const SizedBox(height: 16),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                enabled: !_busy,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Goal name'),
                validator: (value) => (value ?? '').trim().length < 2 ? 'Enter a goal name' : null,
              ),
              TextFormField(
                controller: _target,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Target (whole TZS)'),
                onChanged: (_) => setState(() {}),
                validator: (_) => _minor == null ? 'Enter a valid whole TZS amount' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: _model,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Contribution model'),
                items: const [
                  DropdownMenuItem(value: 'EQUAL', child: Text('Equal monthly contributions')),
                  DropdownMenuItem(value: 'CUSTOM', child: Text('Customized monthly contributions')),
                  DropdownMenuItem(value: 'GROUP_LUMP_SUM', child: Text('Group lump sum')),
                ],
                onChanged: _busy ? null : (value) => setState(() => _model = value!),
              ),
              const SizedBox(height: 12),
              Text('Circle members: $_members'),
              Text('Duration: $_months months'),
              Slider(
                min: 1,
                max: 24,
                divisions: 23,
                value: _months.toDouble(),
                label: '$_months months',
                onChanged: _busy ? null : (value) => setState(() => _months = value.round()),
              ),
              Text('Target date: ${_dateString(_dueDate())}'),
              const SizedBox(height: 12),
              if (_model == 'CUSTOM')
                for (final member in widget.circle.members)
                  TextFormField(
                    controller: _custom[member.userId],
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: "${member.name ?? 'Circle member'} · monthly TZS"),
                    onChanged: (_) => setState(() {}),
                    validator: (value) => _customMinor(value ?? '') == null
                        ? 'Enter a nonnegative whole shilling amount'
                        : null,
                  ),
              if (_model == 'GROUP_LUMP_SUM')
                const Text('Members contribute voluntarily toward the collective target by the target date. No fixed individual amount.'),
              if (total != null && target != null)
                SpCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_model == 'EQUAL' && monthly != null) Text('Monthly per member: ${_money(monthly)}'),
                      if (_model != 'GROUP_LUMP_SUM') Text('Monthly group: ${_money(total ~/ BigInt.from(_months))}'),
                      const Text('Planned total'),
                      Text(_money(total), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
                      Text(
                        total < target
                            ? 'Still to allocate: ${_money(target - total)}'
                            : total > target
                                ? 'Planned amount above target: ${_money(total - target)}'
                                : 'Plan covers target',
                      ),
                      const Text('Planned amounts are commitments, not money already received.'),
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                value: _policy,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Withdrawal rules'),
                items: const [
                  DropdownMenuItem(value: 'MAJORITY_APPROVAL', child: Text('Majority approval')),
                  DropdownMenuItem(value: 'JOINT_APPROVAL', child: Text('Joint approval')),
                  DropdownMenuItem(value: 'DIRECT_PAYMENT', child: Text('Direct merchant payment')),
                  DropdownMenuItem(value: 'INDIVIDUAL_ALLOCATION', child: Text('Individual allocation')),
                ],
                onChanged: _busy ? null : (value) => setState(() => _policy = value!),
              ),
              const SizedBox(height: 8),
              Text(_rules),
              if (_policy == 'JOINT_APPROVAL') ...[
                const Text('Select at least two approvers'),
                for (final member in widget.circle.members)
                  CheckboxListTile(
                    title: Text(member.name ?? 'Circle member'),
                    value: _approvers.contains(member.userId),
                    onChanged: _busy
                        ? null
                        : (checked) => setState(() {
                              if (checked == true) {
                                _approvers.add(member.userId);
                              } else {
                                _approvers.remove(member.userId);
                              }
                            }),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
).hasMatch(value)) return null;
    return BigInt.parse(value) * BigInt.from(100);
  }

  BigInt? get _monthly {
    final target = _minor;
    if (target == null || _members == 0) return null;
    final divisor = BigInt.from(_members * _months * 100);
    return ((target + divisor - BigInt.one) ~/ divisor) * BigInt.from(100);
  }

  Map<String, BigInt>? get _allocations {
    if (_model == 'GROUP_LUMP_SUM') return {};
    if (_model == 'EQUAL') {
      final monthly = _monthly;
      if (monthly == null) return null;
      return {for (final member in widget.circle.members) member.userId: monthly};
    }
    final amounts = <String, BigInt>{};
    for (final entry in _custom.entries) {
      final amount = _customMinor(entry.value.text);
      if (amount == null) return null;
      amounts[entry.key] = amount;
    }
    return amounts;
  }

  BigInt? get _planned {
    if (_model == 'GROUP_LUMP_SUM') return _minor;
    final allocations = _allocations;
    if (allocations == null) return null;
    return allocations.values.fold(BigInt.zero, (sum, amount) => sum + amount) * BigInt.from(_months);
  }

  DateTime _dueDate() {
    final now = DateTime.now();
    final month = DateTime(now.year, now.month + _months, 1);
    final last = DateTime(month.year, month.month + 1, 0).day;
    return DateTime(month.year, month.month, now.day > last ? last : now.day);
  }

  String _dateString(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _money(BigInt amount) => formatMinorUnits(amount.toString(), 'TZS');

  String get _modelLabel => switch (_model) {
    'CUSTOM' => 'Customized monthly commitments',
    'GROUP_LUMP_SUM' => 'Collective lump sum',
    _ => 'Equal monthly commitments',
  };

  String get _rules => switch (_policy) {
    'INDIVIDUAL_ALLOCATION' => 'Members may release only their own confirmed allocation to their own wallet.',
    'JOINT_APPROVAL' => 'Every designated approver other than the requester must approve a release.',
    'DIRECT_PAYMENT' => 'Funds go directly to a verified merchant after the required majority approval.',
    _ => 'A strict majority of active members must agree, counting the requester as one vote.',
  };

  @override
  void dispose() {
    _title.dispose();
    _target.dispose();
    for (final controller in _custom.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy || !_form.currentState!.validate()) return;
    final target = _minor;
    final allocations = _allocations;
    final planned = _planned;
    if (target == null || allocations == null || planned == null || _members == 0) return;
    if (planned < target) {
      showError(context, 'The proposed commitments must cover the goal target.');
      return;
    }
    if (_policy == 'JOINT_APPROVAL' && _approvers.length < 2) {
      showError(context, 'Select at least two designated approvers.');
      return;
    }

    final monthly = _monthly;
    final model = _model;
    final periods = model == 'GROUP_LUMP_SUM' ? 1 : _months;
    final review = model == 'GROUP_LUMP_SUM'
        ? 'Collective target: ${_money(target)}. No fixed individual amount.'
        : widget.circle.members
            .map((member) => "${member.name ?? 'Circle member'}: ${_money(allocations[member.userId]!)} per month")
            .join('\n');
    final title = _title.text.trim();
    final policy = _policy;
    final rules = _rules;
    final due = _dateString(_dueDate());
    final approvers = _approvers.toList();
    final api = AppScope.read(context).circles;

    setState(() => _busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Review and accept goal rules'),
          content: SingleChildScrollView(
            child: Text(
              '$title\nTarget: ${formatMinorUnits(target.toString(), 'TZS')}\n'
              '$_modelLabel\n$review\nPlanned total: ${_money(planned)}\\n'
              'Due date: $due\n\n$rules\n\n'
              'Creating this goal accepts these rules for you. Other members must accept before contributing. '
              'This is simulated money; contributions are not automatic debits.',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Edit')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept and create')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await api.createFundedGoal(
        widget.circle.summary.id,
        title: title,
        targetAmountMinor: target.toString(),
        dueDate: due,
        expectedPerMemberMinor: model == 'EQUAL' ? monthly!.toString() : null,
        contributionModel: model,
        planPeriods: periods,
        commitments: allocations.entries
            .map((entry) => {'userId': entry.key, 'amount': entry.value.toString()})
            .toList(),
        releasePolicy: policy,
        approverUserIds: policy == 'JOINT_APPROVAL' ? approvers : [],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monthly = _monthly;
    final total = _planned;
    final target = _minor;
    return PayScaffold(
      title: 'Create a funded goal',
      bottom: BusyButton(label: 'Review goal and rules', busy: _busy, onPressed: _create),
      children: [
        const InfoNotice(
          text: 'Choose a contribution plan. Commitments are not automatic debits. Every payment requires authorization. All funds are simulated.',
        ),
        const SizedBox(height: 16),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                enabled: !_busy,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Goal name'),
                validator: (value) => (value ?? '').trim().length < 2 ? 'Enter a goal name' : null,
              ),
              TextFormField(
                controller: _target,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Target (whole TZS)'),
                onChanged: (_) => setState(() {}),
                validator: (_) => _minor == null ? 'Enter a valid whole TZS amount' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: _model,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Contribution model'),
                items: const [
                  DropdownMenuItem(value: 'EQUAL', child: Text('Equal monthly contributions')),
                  DropdownMenuItem(value: 'CUSTOM', child: Text('Customized monthly contributions')),
                  DropdownMenuItem(value: 'GROUP_LUMP_SUM', child: Text('Group lump sum')),
                ],
                onChanged: _busy ? null : (value) => setState(() => _model = value!),
              ),
              const SizedBox(height: 12),
              Text('Circle members: $_members'),
              Text('Duration: $_months months'),
              Slider(
                min: 1,
                max: 24,
                divisions: 23,
                value: _months.toDouble(),
                label: '$_months months',
                onChanged: _busy ? null : (value) => setState(() => _months = value.round()),
              ),
              Text('Target date: ${_dateString(_dueDate())}'),
              const SizedBox(height: 12),
              if (_model == 'CUSTOM')
                for (final member in widget.circle.members)
                  TextFormField(
                    controller: _custom[member.userId],
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: "${member.name ?? 'Circle member'} · monthly TZS"),
                    onChanged: (_) => setState(() {}),
                    validator: (value) => _customMinor(value ?? '') == null
                        ? 'Enter a nonnegative whole shilling amount'
                        : null,
                  ),
              if (_model == 'GROUP_LUMP_SUM')
                const Text('Members contribute voluntarily toward the collective target by the target date. No fixed individual amount.'),
              if (total != null && target != null)
                SpCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_model == 'EQUAL' && monthly != null) Text('Monthly per member: ${_money(monthly)}'),
                      if (_model != 'GROUP_LUMP_SUM') Text('Monthly group: ${_money(total ~/ BigInt.from(_months))}'),
                      const Text('Planned total'),
                      Text(_money(total), style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
                      Text(
                        total < target
                            ? 'Still to allocate: ${_money(target - total)}'
                            : total > target
                                ? 'Planned amount above target: ${_money(total - target)}'
                                : 'Plan covers target',
                      ),
                      const Text('Planned amounts are commitments, not money already received.'),
                    ],
                  ),
                ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                value: _policy,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Withdrawal rules'),
                items: const [
                  DropdownMenuItem(value: 'MAJORITY_APPROVAL', child: Text('Majority approval')),
                  DropdownMenuItem(value: 'JOINT_APPROVAL', child: Text('Joint approval')),
                  DropdownMenuItem(value: 'DIRECT_PAYMENT', child: Text('Direct merchant payment')),
                  DropdownMenuItem(value: 'INDIVIDUAL_ALLOCATION', child: Text('Individual allocation')),
                ],
                onChanged: _busy ? null : (value) => setState(() => _policy = value!),
              ),
              const SizedBox(height: 8),
              Text(_rules),
              if (_policy == 'JOINT_APPROVAL') ...[
                const Text('Select at least two approvers'),
                for (final member in widget.circle.members)
                  CheckboxListTile(
                    title: Text(member.name ?? 'Circle member'),
                    value: _approvers.contains(member.userId),
                    onChanged: _busy
                        ? null
                        : (checked) => setState(() {
                              if (checked == true) {
                                _approvers.add(member.userId);
                              } else {
                                _approvers.remove(member.userId);
                              }
                            }),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
