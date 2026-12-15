import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/connectivity.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/provider_connection.dart';

SampleProviderSnapshot verified(OperationsPreview scope,SampleAccount account,{TransactionChannel? channel=TransactionChannel.data}){
  final flow=SampleProviderConnection(scope.providerFixture(account));
  flow.authorize(channel);
  flow.receive(SampleProviderOutcome.approved,channel);
  if(flow.stage==ProviderLinkStage.deviceActivation)flow.activateSampleBankDevice(channel);
  flow.synchronize(channel);
  return flow.snapshot!;
}
void main(){
  test('approved sample authorization and synchronization required before connection',(){
    final scope=OperationsPreview();
    final a=scope.account('WK-06');
    final flow=SampleProviderConnection(scope.providerFixture(a));
    expect(a.connected,false);
    expect(()=>flow.synchronize(TransactionChannel.data),throwsStateError);
    flow.authorize(TransactionChannel.data);
    expect(flow.snapshot,isNull);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    expect(flow.stage,ProviderLinkStage.deviceActivation);
    expect(a.connected,false);
    expect(()=>flow.synchronize(TransactionChannel.data),throwsStateError);
    flow.activateSampleBankDevice(TransactionChannel.data);
    flow.synchronize(TransactionChannel.data);
    scope.connectVerifiedSample(a.id,flow.snapshot!);
    expect(a.connected,true);
    expect(a.providerSnapshot!.fixture.accountId,a.id);
  });
  test('pending, denied and unavailable responses never create a connection',(){
    for(final outcome in [SampleProviderOutcome.pending,SampleProviderOutcome.denied,SampleProviderOutcome.unavailable]){
      final scope=OperationsPreview();
      final a=scope.account('WK-06');
      final flow=SampleProviderConnection(scope.providerFixture(a));
      flow.authorize(TransactionChannel.data);
      flow.receive(outcome,TransactionChannel.data);
      expect(flow.snapshot,isNull);
      expect(a.connected,false);
      expect(flow.canAuthorize,true);
      expect(()=>flow.synchronize(TransactionChannel.data),throwsStateError);
    }
  });
  test('no route or USSD cannot establish sample link; zero-rated can',(){
    final scope=OperationsPreview();
    final a=scope.account('WK-06');
    final flow=SampleProviderConnection(scope.providerFixture(a));
    flow.authorize(null);
    expect(flow.stage,ProviderLinkStage.unavailable);
    flow.authorize(TransactionChannel.ussd);
    expect(flow.stage,ProviderLinkStage.unavailable);
    flow.authorize(TransactionChannel.zeroRated);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.zeroRated);
    flow.activateSampleBankDevice(TransactionChannel.zeroRated);
    flow.synchronize(TransactionChannel.zeroRated);
    scope.environment=SampleEnvironment.withoutBundle;
    scope.connectVerifiedSample(a.id,flow.snapshot!);
    expect(a.connected,true);
  });
  test('loss of route during verification or sync fails closed',(){
    final scope=OperationsPreview();
    final flow=SampleProviderConnection(scope.providerFixture(scope.account('WK-01')));
    flow.authorize(TransactionChannel.data);
    flow.receive(SampleProviderOutcome.approved,null);
    expect(flow.stage,ProviderLinkStage.unavailable);
    expect(flow.snapshot,isNull);
    flow.authorize(TransactionChannel.zeroRated);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.zeroRated);
    flow.synchronize(TransactionChannel.ussd);
    expect(flow.snapshot,isNull);
    expect(flow.stage,ProviderLinkStage.unavailable);
  });
  test('imported history never changes cash, float, volume or business collections',(){
    final a=OperationsPreview(),b=OperationsPreview(wakala:false);
    final agent=a.account('WK-01'),merchant=b.account('BZ-01');
    final imported=verified(a,agent);
    a.connectVerifiedSample(agent.id,imported);
    b.connectVerifiedSample(merchant.id,verified(b,merchant));
    expect(imported.history.single.amountTzs,5000);
    expect(agent.balance,950000);expect(a.cash,1200000);
    expect(a.entries,isEmpty);expect(a.agencyVolume,0);
    expect(b.entries,isEmpty);expect(b.collected,0);
    final e=a.start(Service.cashIn,agent.id,10000,'SAMPLE-NEXT');
    a.resolve(e,true);
    a.connectVerifiedSample(agent.id,imported);
    expect(agent.balance,940000);
    expect(a.agencyVolume,10000);
    expect(()=>b.connectVerifiedSample(merchant.id,imported),throwsStateError);
  });
  test('additional accounts need separate sample profiles and cannot duplicate a connection',(){
    final scope=OperationsPreview();
    final candidate=scope.sampleAccountCandidate('M-Pesa');
    final snapshot=verified(scope,candidate);
    final linked=scope.addVerifiedSampleAccount(snapshot);
    expect(linked.connected,true);
    expect(linked.id,candidate.id);
    expect(linked.balance,0);
    expect(()=>scope.addVerifiedSampleAccount(snapshot),throwsStateError);
    expect(scope.account('WK-01').balance,950000);
    scope.setConnected(linked.id,false);
    expect(linked.providerSnapshot,isNull);
  });
}
