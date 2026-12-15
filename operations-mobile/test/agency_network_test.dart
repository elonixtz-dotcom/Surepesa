import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/agency_network.dart';
import 'package:surepesa/operations/agency_applications.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/provider_connection.dart';
import 'package:surepesa/operations/connectivity.dart';

SampleProviderSnapshot verified(OperationsPreview s,SampleAccount a){
  final f=SampleProviderConnection(s.providerFixture(a));
  f.authorize(TransactionChannel.data);
  f.receive(SampleProviderOutcome.approved,TransactionChannel.data);
  if(f.stage==ProviderLinkStage.deviceActivation)f.activateSampleBankDevice(TransactionChannel.data);
  f.synchronize(TransactionChannel.data);
  return f.snapshot!;
}
void main(){
  test('outlet records and funds remain separate; aggregate is reporting only',(){
    final main=OperationsPreview();
    final n=AgencyNetwork(main,AgencyApplications());
    final before=n.totalFloat;
    final a=n.create('Mikocheni'),b=n.create('Sinza');
    expect(a.scope.accounts,isEmpty);
    expect(a.scope.cash,0);expect(a.scope.refillReserve,0);expect(a.scope.totalFloat,0);
    expect(n.totalFloat,before);expect(n.totalCash,1200000);
    final candidate=a.scope.sampleAccountCandidate('M-Pesa');
    final snapshot=verified(a.scope,candidate);
    expect(()=>b.scope.addVerifiedSampleAccount(snapshot),throwsStateError);
    final account=a.scope.addVerifiedSampleAccount(snapshot);
    expect(b.scope.canUseAccount(account,Service.cashIn),false);
    a.recordSampleOpening(cash:100000,reserve:200000,confirmed:true);
    expect(()=>a.recordSampleOpening(cash:100000,reserve:200000,confirmed:true),throwsStateError);
    final e=a.scope.start(Service.refill,account.id,50000,'SAMPLE-FUND',payerMethod:'Sample super-agent');
    a.scope.resolve(e,true);
    expect(a.scope.totalFloat,50000);
    expect(b.scope.totalFloat,0);expect(main.totalFloat,before);expect(n.totalFloat,before+50000);
    expect(n.totalCash,1300000);
    expect(main.entries,isEmpty);expect(b.scope.entries,isEmpty);
    n.select(a.id);expect(n.active,a);
    n.select(b.id);expect(n.active,b);
    expect(n.active.scope.entries,isEmpty);
    n.setEnvironment(SampleEnvironment.noNetwork);
    expect(n.outlets.every((o)=>!o.scope.online),true);
  });
  test('planned team assignments are outlet-specific and grant no financial access',(){
    final n=AgencyNetwork(OperationsPreview(),AgencyApplications());
    final a=n.create('Mwenge'),b=n.create('Mbezi');
    a.assignSampleOperator('SAMPLE-OP-01',OutletRole.operator);
    expect(()=>a.assignSampleOperator('SAMPLE-OP-01',OutletRole.supervisor),throwsStateError);
    b.assignSampleOperator('SAMPLE-OP-01',OutletRole.supervisor);
    expect(n.operatorAssignments,2);
    expect(a.scope.connected,isEmpty);expect(b.scope.connected,isEmpty);
    expect(()=>n.create('mwenge'),throwsStateError);
    a.removeSampleOperator(a.assignments.single);
    expect(n.operatorAssignments,1);
    expect(b.assignments.single.role,OutletRole.supervisor);
    expect(identical(a.applications,b.applications),false);
    expect(()=>AgencyNetwork(OperationsPreview(wakala:false),AgencyApplications()),throwsArgumentError);
  });
}
