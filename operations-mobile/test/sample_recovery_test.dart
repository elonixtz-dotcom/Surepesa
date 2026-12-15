import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/core/theme.dart';
import 'package:surepesa/operations/connectivity.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/provider_connection.dart';
import 'package:surepesa/operations/workspace.dart';

SampleProviderSnapshot approve(OperationsPreview scope, SampleAccount account) {
  final flow = SampleProviderConnection(scope.providerFixture(account));
  flow.authorize(scope.channel);
  flow.receive(SampleProviderOutcome.approved, scope.channel);
  if (flow.stage == ProviderLinkStage.deviceActivation) {
    flow.activateSampleBankDevice(scope.channel);
  }
  flow.synchronize(scope.channel);
  return flow.snapshot!;
}

void main() {
  test('replacement bank authorization keeps the same account and balance', () {
    final scope = OperationsPreview();
    final account = scope.account('WK-05');
    final old = approve(scope, account);
    scope.connectVerifiedSample(account.id, old);
    final entry = scope.start(Service.cashIn, account.id, 5000, 'SAMPLE');
    expect(() => scope.beginSampleRecovery(account.id), throwsStateError);
    scope.resolve(entry, true);
    final balances = (scope.cash, account.balance);
    scope.environment = SampleEnvironment.dataUnavailable;
    expect(() => scope.beginSampleRecovery(account.id), throwsStateError);
    expect(scope.canUseAccount(scope.account('WK-01'), Service.cashIn), isTrue);
    scope.environment = SampleEnvironment.withoutBundle;
    scope.beginSampleRecovery(account.id);
    expect(account.recoveryPending, isTrue);
    expect(scope.canUseAccount(account, Service.cashIn), isFalse);
    expect(() => scope.setConnected(account.id, true), throwsStateError);
    expect(
        () => scope.connectVerifiedSample(account.id, old), throwsStateError);
    final replacement = approve(scope, account);
    expect(replacement.sampleDeviceReference, isNot(old.sampleDeviceReference));
    expect(replacement.history.single.reference, old.history.single.reference);
    scope.connectVerifiedSample(account.id, replacement);
    expect(account.recoveryPending, isFalse);
    expect(scope.canUseAccount(account, Service.cashIn), isTrue);
    expect(scope.entries.single, same(entry));
    expect((scope.cash, account.balance), balances);
    expect(scope.commissionReport.imported.reportedCount, 1);
  });

  testWidgets('masked Wakala account can pause and resume recovery',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = OperationsPreview();
    final account = scope.account('WK-01');
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: OperationsWorkspace(
        workspace: WorkspaceType.wakala,
        initialAgencyAccounts: const {'WK-01'},
        initialAgencyPreview: scope,
      ),
    ));
    await tester.tap(find.byTooltip('Hide financial details'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'safety menu');
    await tester.tap(find.text('Account & device safety'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try sample recovery'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'account chooser');
    expect(find.text(account.label), findsNothing);
    await tester.tap(find.text('Account 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suspend and verify'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'verification route');
    expect(account.recoveryPending, isTrue);
    await tester.tap(find.text('Continue later'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text('Accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request test recovery approval'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pumpAndSettle();
    expect(find.text(account.label), findsNothing);
    expect(find.text('TZS 950,000'), findsNothing);
    await tester.tap(find.text('Restore sample account'));
    await tester.pumpAndSettle();
    expect(account.connected, isTrue);
    expect(account.recoveryPending, isFalse);
    expect(tester.takeException(), isNull);
  });
}
