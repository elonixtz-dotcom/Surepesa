import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/core/theme.dart';
import 'package:surepesa/operations/agency_applications.dart';
import 'package:surepesa/operations/agency_network.dart';
import 'package:surepesa/operations/commission_reporting.dart';
import 'package:surepesa/operations/connectivity.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/provider_connection.dart';
import 'package:surepesa/operations/workspace.dart';

SampleProviderSnapshot _verified(
  OperationsPreview scope,
  SampleAccount account,
) {
  const channel = TransactionChannel.data;
  final flow = SampleProviderConnection(scope.providerFixture(account))
    ..authorize(channel)
    ..receive(SampleProviderOutcome.approved, channel);
  if (flow.stage == ProviderLinkStage.deviceActivation) {
    flow.activateSampleBankDevice(channel);
  }
  flow.synchronize(channel);
  return flow.snapshot!;
}

void main() {
  test(
    'provider references are deduplicated within each account and source',
    () {
      CommissionRecord observation(
        CommissionSource source,
        String outletId,
        String accountId,
      ) => CommissionRecord(
        source: source,
        outletId: outletId,
        accountId: accountId,
        provider: 'M-Pesa',
        reference: 'SAMPLE-REPEATED',
        amountTzs: 50,
      );

      final initial = observation(CommissionSource.imported, 'MAIN', 'WK-01');
      final report = CommissionReport([
        initial,
        observation(CommissionSource.imported, 'MAIN', 'WK-01'),
        observation(CommissionSource.imported, 'MAIN', 'WK-07'),
        observation(CommissionSource.imported, 'OUT-1', 'WK-OUT-1-08'),
        observation(CommissionSource.currentSession, 'MAIN', 'WK-01'),
      ]);

      expect(report.records.length, 4);
      expect(report.imported.totalTzs, 150);
      expect(report.currentSession.totalTzs, 50);
      expect(report.byOutlet['MAIN']!.imported.reportedCount, 2);
      expect(report.byAccount['WK-01']!.imported.reportedCount, 1);
    },
  );

  test(
    'cash-out reports once after handover and commission changes no balances',
    () {
      final scope = OperationsPreview();
      const requestKey = 'commission-cash-out-01';
      final entry = scope.start(
        Service.cashOut,
        'WK-01',
        50000,
        'SAMPLE-OUT',
        requestKey: requestKey,
      );
      expect(scope.commissionReport.currentSession.reportedCount, 0);
      expect(scope.commissionReport.currentSession.missingCount, 0);

      scope.resolve(entry, true);
      expect(entry.status, PreviewStatus.confirmed);
      expect(scope.commissionReport.currentSession.totalTzs, isNull);
      expect(scope.commissionReport.currentSession.reportedCount, 0);
      expect(scope.commissionReport.currentSession.missingCount, 0);
      expect(scope.account('WK-01').balance, 1000000);
      expect(scope.cash, 1200000);

      scope.environment = SampleEnvironment.dataUnavailable;
      final replay = scope.start(
        Service.cashOut,
        'WK-01',
        50000,
        'SAMPLE-OUT',
        requestKey: requestKey,
      );
      expect(replay, same(entry));
      scope.resolve(replay, true);
      scope.recordCash(entry);
      scope.recordCash(replay);

      final report = scope.commissionReport.currentSession;
      expect(report.totalTzs, 75);
      expect(report.reportedCount, 1);
      expect(report.missingCount, 0);
      expect(scope.account('WK-01').balance, 1000000);
      expect(scope.cash, 1150000);
      expect(scope.refillReserve, 1000000);
    },
  );

  test(
    'zero and unreported commission are distinct from failed or open work',
    () {
      final scope = OperationsPreview();
      // Two different transactions can have the same user-entered reference.
      const reference = 'SAMPLE-SHARED';
      final zero = scope.start(Service.send, 'WK-01', 10000, reference);
      scope.resolve(zero, true);
      final missing = scope.start(Service.bill, 'WK-03', 10000, reference);
      scope.resolve(missing, true);
      final failed = scope.start(Service.cashIn, 'WK-02', 10000, 'SAMPLE-FAIL');
      scope.resolve(failed, false);
      final refill = scope.start(
        Service.refill,
        'WK-02',
        10000,
        'SAMPLE-REFILL',
        payerMethod: 'Sample super-agent',
      );
      scope.resolve(refill, true);
      scope.start(Service.cashOut, 'WK-04', 10000, 'SAMPLE-PENDING');

      final report = scope.commissionReport;
      expect(report.currentSession.totalTzs, 0);
      expect(report.currentSession.reportedCount, 1);
      expect(report.currentSession.missingCount, 1);
      expect(report.byAccount['WK-01']!.currentSession.totalTzs, 0);
      final missingAccount = report.byAccount['WK-03']!.currentSession;
      expect(missingAccount.totalTzs, isNull);
      expect(missingAccount.reportedCount, 0);
      expect(missingAccount.missingCount, 1);
      expect(report.byProvider['M-Pesa']!.currentSession.reportedCount, 1);
      expect(report.byProvider['Airtel Money']!.currentSession.missingCount, 1);
    },
  );

  test(
    'network separates outlets, accounts and imported history after replay',
    () {
      final main = OperationsPreview();
      final firstAccount = main.account('WK-01');
      final network = AgencyNetwork(main, AgencyApplications());
      final outlet = network.create('Mikocheni');
      final alternate = outlet.scope;

      void linkMain() {
        main.connectVerifiedSample(
          firstAccount.id,
          _verified(main, firstAccount),
        );
      }

      linkMain();
      linkMain();
      main.setConnected(firstAccount.id, false);
      linkMain();
      final alternateAccount = alternate.addVerifiedSampleAccount(
        _verified(alternate, alternate.sampleAccountCandidate('M-Pesa')),
      );
      outlet.recordSampleOpening(cash: 30000, reserve: 0, confirmed: true);
      final first = main.start(
        Service.cashIn,
        firstAccount.id,
        10000,
        'SAMPLE-ONE',
      );
      final second = alternate.start(
        Service.cashOut,
        alternateAccount.id,
        20000,
        'SAMPLE-ONE',
      );
      main.resolve(first, true);
      alternate.resolve(second, true);
      alternate.recordCash(second);
      network.select(outlet.id);

      final report = network.commissionReport;
      expect(main.commissionReport.imported.totalTzs, 50);
      expect(alternate.commissionReport.imported.totalTzs, 50);
      expect(report.imported.totalTzs, 100);
      expect(report.imported.reportedCount, 2);
      expect(report.currentSession.totalTzs, 150);
      expect(report.currentSession.reportedCount, 2);
      expect(report.byOutlet['MAIN']!.currentSession.totalTzs, 75);
      expect(report.byOutlet[outlet.id]!.imported.totalTzs, 50);
      expect(report.byAccount[firstAccount.id]!.imported.reportedCount, 1);
      expect(
        report.byAccount[alternateAccount.id]!.currentSession.reportedCount,
        1,
      );
      expect(report.byProvider['M-Pesa']!.currentSession.reportedCount, 2);
      expect(main.cash, 1210000);
      expect(firstAccount.balance, 940000);
      expect(alternate.cash, 10000);
      expect(alternateAccount.balance, 20000);
    },
  );

  testWidgets('commission amounts and breakdowns follow the privacy cover', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final agency = OperationsPreview();
    final account = agency.account('WK-01');
    agency.connectVerifiedSample(account.id, _verified(agency, account));
    final entry = agency.start(Service.send, account.id, 10000, 'SAMPLE-ZERO');
    agency.resolve(entry, true);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: OperationsWorkspace(
          workspace: WorkspaceType.wakala,
          initialAgencyPreview: agency,
        ),
      ),
    );

    Future<void> openReport() async {
      final action = find.text('Commission reports');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    await openReport();
    expect(find.text('Current session'), findsOneWidget);
    expect(find.text('Imported history'), findsOneWidget);
    expect(find.text('TZS 0'), findsOneWidget);
    expect(find.text('TZS 50'), findsOneWidget);
    expect(find.text('By provider'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Hide financial details'));
    await tester.pumpAndSettle();
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
    await openReport();
    expect(find.text('Commission details hidden'), findsOneWidget);
    expect(find.text('TZS 0'), findsNothing);
    expect(find.text('TZS 50'), findsNothing);
    expect(find.text('By provider'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
