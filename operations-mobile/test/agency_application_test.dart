import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/agency_applications.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/provider_connection.dart';
import 'package:surepesa/operations/connectivity.dart';

void main(){
  test('new agent application cannot create funds or activate before sample approval',(){
    final scope=OperationsPreview();
    final store=AgencyApplications();
    final before=scope.accounts.length;
    final a=store.submit(scope,provider:'M-Pesa',businessRef:'SAMPLE-NEW',businessType:'Individual',capital:2000000,confirmed:true);
    expect(a.status,AgencyApplicationStatus.pending);
    expect(()=>store.candidate(scope,a),throwsStateError);
    expect(scope.accounts.length,before);
    store.review(scope,a,approved:true);
    final candidate=store.candidate(scope,a);
    final flow=SampleProviderConnection(scope.providerFixture(candidate));
    flow.authorize(TransactionChannel.data);
    flow.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    flow.synchronize(TransactionChannel.data);
    expect(flow.snapshot!.history,isEmpty);
    final linked=store.activate(scope,a,flow.snapshot!);
    expect(linked.newAgency,true);
    expect(linked.balance,0);
    expect(a.status,AgencyApplicationStatus.activated);
    expect(scope.entries,isEmpty);
    expect(()=>store.activate(scope,a,flow.snapshot!),throwsStateError);
  });
  test('bank applications retain device activation and business stays excluded',(){
    final scope=OperationsPreview();
    final store=AgencyApplications();
    final a=store.submit(scope,provider:'NBC',businessRef:'SAMPLE-BANK',businessType:'Company',capital:2000000,confirmed:true);
    store.review(scope,a,approved:true);
    final f=SampleProviderConnection(scope.providerFixture(store.candidate(scope,a)));
    f.authorize(TransactionChannel.data);
    f.receive(SampleProviderOutcome.approved,TransactionChannel.data);
    expect(f.stage,ProviderLinkStage.deviceActivation);
    expect(()=>f.synchronize(TransactionChannel.data),throwsStateError);
    f.activateSampleBankDevice(TransactionChannel.data);
    f.synchronize(TransactionChannel.data);
    expect(store.activate(scope,a,f.snapshot!).providerSnapshot!.bankDeviceActivated,true);
    expect(()=>store.submit(OperationsPreview(wakala:false),provider:'NBC',businessRef:'SAMPLE-BUSINESS',businessType:'Company',capital:10000,confirmed:true),throwsStateError);
  });
  test('denied, duplicate, and offline applications do not unlock accounts',(){
    final scope=OperationsPreview();
    final store=AgencyApplications();
    final a=store.submit(scope,provider:'CRDB',businessRef:'SAMPLE-ONE',businessType:'Company',capital:2000000,confirmed:true);
    expect(()=>store.submit(scope,provider:'CRDB',businessRef:'SAMPLE-ONE',businessType:'Company',capital:2000000,confirmed:true),throwsStateError);
    store.review(scope,a,approved:false);
    expect(()=>store.candidate(scope,a),throwsStateError);
    scope.environment=SampleEnvironment.noNetwork;
    expect(()=>store.submit(scope,provider:'M-Pesa',businessRef:'SAMPLE-OFFLINE',businessType:'Individual',capital:10000,confirmed:true),throwsStateError);
  });
}
