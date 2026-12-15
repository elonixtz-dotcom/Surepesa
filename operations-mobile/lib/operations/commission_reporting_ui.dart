import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'agency_network.dart';
import 'commission_reporting.dart';
import 'provider_mark.dart';

Future<void> openCommissionReports(
  BuildContext context, {
  required AgencyNetwork network,
  required bool hidden,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _CommissionPage(network: network, hidden: hidden),
  ),
);

class _CommissionPage extends StatefulWidget {
  const _CommissionPage({required this.network, required this.hidden});

  final AgencyNetwork network;
  final bool hidden;

  @override
  State<_CommissionPage> createState() => _CommissionPageState();
}

class _CommissionPageState extends State<_CommissionPage> {
  static const _allOutlets = 'ALL';

  late String _scopeId = widget.network.active.id;

  List<Widget> _details() {
    final network = widget.network;
    final combined = _scopeId == _allOutlets;
    final outlets = network.outlets;
    final selectedOutlets = combined
        ? outlets
        : outlets.where((outlet) => outlet.id == _scopeId).toList();
    final report = combined
        ? network.commissionReport
        : selectedOutlets.single.scope.commissionReport;
    final outletReports = combined
        ? report.byOutlet
        : {_scopeId: report};
    final accountReports = {
      for (final outlet in selectedOutlets)
        outlet.id: outletReports[outlet.id]?.byAccount,
    };

    return [
      if (outlets.length > 1) ...[
        DropdownButtonFormField<String>(
          initialValue: _scopeId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Report scope'),
          items: [
            for (final outlet in outlets)
              DropdownMenuItem(
                value: outlet.id,
                child: Text(outlet.name, overflow: TextOverflow.ellipsis),
              ),
            const DropdownMenuItem(
              value: _allOutlets,
              child: Text('All outlets'),
            ),
          ],
          onChanged: (id) {
            if (id != null) setState(() => _scopeId = id);
          },
        ),
        const SizedBox(height: 10),
      ],
      DecoratedBox(
        decoration: BoxDecoration(
          color: SpColors.night,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: _CommissionAmounts(report: report, dark: true),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Simulated provider amounts. Reporting does not change cash or float.',
        style: TextStyle(color: SpColors.ink2, fontSize: 12),
      ),
      const SizedBox(height: 12),
      _Breakdown(
        title: 'By provider',
        rows: [
          for (final provider in report.byProvider.entries)
            _BreakdownRow(
              title: provider.key,
              mark: ProviderMark(provider.key, width: 44, height: 30),
              report: provider.value,
            ),
        ],
      ),
      _Breakdown(
        title: 'By account',
        rows: [
          for (final outlet in selectedOutlets)
            for (final account in outlet.scope.accounts)
              if (accountReports[outlet.id]?[account.id] case final accountReport?)
                _BreakdownRow(
                  title: account.label,
                  subtitle: combined
                      ? '${account.provider} · ${outlet.name}'
                      : account.provider,
                  report: accountReport,
                ),
        ],
      ),
      if (combined)
        _Breakdown(
          title: 'By outlet',
          rows: [
            for (final outlet in outlets)
              if (outletReports[outlet.id] case final outletReport?)
                _BreakdownRow(title: outlet.name, report: outletReport),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: SpColors.ground,
    appBar: AppBar(title: const Text('Commission reports')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: widget.hidden
                ? const [
                    InfoNotice(
                      text: 'Commission details hidden',
                      icon: Icons.lock_outline_rounded,
                      tone: PillTone.neutral,
                    ),
                    SizedBox(height: 8),
                    Text('Return to Reports and choose Show to see the details.'),
                  ]
                : _details(),
          ),
        ),
      ),
    ),
  );
}

class _CommissionAmounts extends StatelessWidget {
  const _CommissionAmounts({required this.report, this.dark = false});

  final CommissionReport report;
  final bool dark;

  Widget _amount(String label, CommissionSummary summary) {
    final total = summary.totalTzs;
    final captionColor = dark ? SpColors.onNightSoft : SpColors.ink2;
    final missing = summary.missingCount;
    final amount = switch (total) {
      final value? => formatMoney(value.toString(), 'TZS'),
      null when missing > 0 => 'Not reported',
      null => 'No records',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: captionColor)),
        const SizedBox(height: 4),
        Text(
          amount,
          style: moneyStyle(
            size: dark ? 19 : 14,
            color: dark ? Colors.white : SpColors.ink,
          ),
        ),
        if (missing > 0)
          Text(
            missing == 1 ? '1 amount unavailable' : '$missing amounts unavailable',
            style: TextStyle(fontSize: 11, color: captionColor),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: _amount('Current session', report.currentSession)),
      const SizedBox(width: 10),
      Expanded(child: _amount('Imported history', report.imported)),
    ],
  );
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ExpansionTile(
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows.isEmpty
          ? const [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text('No commission records in this scope.'),
              ),
            ]
          : rows,
    ),
  );
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.title,
    required this.report,
    this.subtitle,
    this.mark,
  });

  final String title;
  final CommissionReport report;
  final String? subtitle;
  final Widget? mark;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Divider(),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (mark case final mark?) ...[mark, const SizedBox(width: 8)],
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            if (subtitle case final subtitle?)
              Text(subtitle, style: const TextStyle(fontSize: 12, color: SpColors.ink2)),
            const SizedBox(height: 6),
            _CommissionAmounts(report: report),
          ],
        ),
      ),
    ],
  );
}
