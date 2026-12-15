import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/connectivity.dart';
import 'package:surepesa/operations/provider_connection.dart';

void main(){
  test('bank agency requires approval and explicit sample phone activation',(){
    final scope=OperationsPreview();
    final a=scope.account('WK-05');
    expect(a.connected,false);
    expect(()=>scope.setConnected(a.id,true),throwsStateError);
    final flow=SampleProviderConnection(scope.providerFixture(a));
    expect(()=>flow.activateSampleBankDevice(TransactionChannel.data),throwsStateError);
    flow.authorize(TransactionChannel.data);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    expect(flow.stage,ProviderLinkStage.deviceActivation);
    expect(flow.snapshot,isNull);
    expect(()=>flow.synchronize(TransactionChannel.data),throwsStateError);
    flow.activateSampleBankDevice(TransactionChannel.data);
    flow.synchronize(TransactionChannel.data);
    final snapshot=flow.snapshot!;
    expect(snapshot.bankDeviceActivated,true);
    scope.connectVerifiedSample(a.id,snapshot);
    expect(scope.canUseAccount(a,Service.cashOut),true);
    expect(scope.canUseAccount(a,Service.airtime),false);
    expect(scope.canUseAccount(a,Service.refill),false);
    expect(scope.canUseAccount(a,Service.collection),false);
    final e=scope.start(Service.cashOut,a.id,50000,'SAMPLE-BANK');
    scope.environment=SampleEnvironment.dataUnavailable;
    expect(()=>scope.resolve(e,true),throwsStateError);
    expect(e.status,PreviewStatus.pending);
    scope.environment=SampleEnvironment.withoutBundle;
    scope.resolve(e,true);
    expect(e.status,PreviewStatus.confirmed);
    expect(scope.cash,1200000);
    scope.recordCash(e);
    expect(scope.cash,1150000);
    scope.setConnected(a.id,false);
    expect(a.providerSnapshot,isNull);
    expect(scope.canUseAccount(a,Service.cashOut),false);
  });
  test('bank device activation fails closed when data route is lost',(){
    final scope=OperationsPreview();
    final a=scope.account('WK-06');
    final flow=SampleProviderConnection(scope.providerFixture(a));
    flow.authorize(TransactionChannel.data);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    flow.activateSampleBankDevice(TransactionChannel.ussd);
    expect(flow.stage,ProviderLinkStage.unavailable);
    expect(flow.snapshot,isNull);
    expect(a.connected,false);
  });
  test('Business bank collection connection does not use Wakala device registration',(){
    final scope=OperationsPreview(wakala:false);
    final a=scope.account('BZ-04');
    final flow=SampleProviderConnection(scope.providerFixture(a));
    flow.authorize(TransactionChannel.data);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    expect(flow.stage,ProviderLinkStage.synchronizing);
    flow.synchronize(TransactionChannel.data);
    expect(flow.snapshot!.bankDeviceActivated,false);
    scope.connectVerifiedSample(a.id,flow.snapshot!);
    expect(scope.canUseAccount(a,Service.collection),true);
  });
}
