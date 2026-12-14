import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surepesa/operations/api.dart';

const workspaceId='f596d700-5430-42a4-8e21-94de3ebd7245';
const accountId='f596d700-5430-42a4-8e21-94de3ebd7246';
final wakala=OperationsScope(workspaceId,OperationsKind.wakala,'Sample Wakala');
final business=OperationsScope(workspaceId,OperationsKind.business,'Sample Business');
const key='sample-idempotency-0001';
final origin=Uri.parse('https://sandbox.example.test');
OperationsApi api(MockClient transport,{Future<String?> Function()? token}) =>
  OperationsApi(origin:origin,token:token??() async=>'synthetic-session',transport:transport);

void main() {
  test('minor units and explicit sandbox range',(){
    expect(OperationsApi.amountMinor(50000),'5000000');
    expect(OperationsApi.amountMinor(0,count:true),'0');
    expect(()=>OperationsApi.amountMinor(99),throwsArgumentError);
    expect(()=>OperationsApi.amountMinor(10000001),throwsArgumentError);
  });
  test('origin must be HTTPS and contain no path or credentials',(){
    final transport=MockClient((_) async=>http.Response('{}',200));
    for (final value in ['http://sandbox.example.test','https://sandbox.example.test/path','https://user:pass@sandbox.example.test','https://sandbox.example.test/?x=y']){
      expect(()=>OperationsApi(origin:Uri.parse(value),token:() async=>'sample',transport:transport),throwsArgumentError);
    }
  });
  test('agency mutation has scoped path, exact minor amount and original key',() async{
    var calls=0;
    final c=api(MockClient((r)async{
      calls++;
      expect(r.url.path,'/v1/workspaces/$workspaceId/agency/operations');
      expect(r.headers['authorization'],'Bearer synthetic-session');
      expect(r.headers['idempotency-key'],key);
      expect(jsonDecode(r.body),{'accountId':accountId,'service':'CASH_OUT','amountMinor':'5000000','reference':'SAMPLE-ABC'});
      return http.Response('{"sandbox":true,"state":"AWAITING_PROVIDER"}',201);
    }));
    final result=await c.startAgency(wakala,accountId:accountId,service:AgencyService.cashOut,tzs:50000,reference:'SAMPLE-ABC',key:key);
    expect(result['state'],'AWAITING_PROVIDER');
    expect(calls,1);
  });
  test('workspace mismatch is rejected before transport',(){
    final c=api(MockClient((_)async=>throw StateError('must not send')));
    expect(()=>c.agencyPosition(business),throwsArgumentError);
    expect(()=>c.businessSummary(wakala),throwsArgumentError);
  });
  test('missing session never transmits request',()async{
    final c=api(MockClient((_)async=>throw StateError('must not send')),token:()async=>null);
    await expectLater(c.workspaces(),throwsA(isA<OperationsApiException>().having((e)=>e.kind,'kind',ApiFailure.sessionRequired)));
  });
  test('read requires explicit sandbox response',()async{
    final c=api(MockClient((_)async=>http.Response('{"workspaces":[]}',200)));
    await expectLater(c.workspaces(),throwsA(isA<OperationsApiException>().having((e)=>e.kind,'kind',ApiFailure.invalidResponse)));
  });
  test('unknown mutation outcome does not retry automatically',()async{
    var calls=0;
    final c=api(MockClient((_)async{calls++;return http.Response('unavailable',503);}));
    await expectLater(c.confirmSampleHandover(wakala,accountId),throwsA(isA<OperationsApiException>().having((e)=>e.kind,'kind',ApiFailure.outcomeUnknown)));
    expect(calls,1);
  });
  test('checkout is same-origin and never receives session token',()async{
    var calls=0;
    final c=api(MockClient((r)async{
      calls++;
      expect(r.headers['authorization'],isNull);
      expect(jsonDecode(r.body),{'method':'M-Pesa'});
      return http.Response('{"sandbox":true}',200);
    }),token:()async=>throw StateError('must not request token'));
    final signed=accountId+'.'+List.filled(43,'A').join();
    await c.chooseSampleMethod(origin.replace(path:'/checkout/$signed'),'M-Pesa');
    expect(()=>c.chooseSampleMethod(Uri.parse('https://other.example.test/checkout/$signed'),'M-Pesa'),throwsArgumentError);
    expect(calls,1);
  });
  test('server workspaces decode verified kind, not a local role toggle',()async{
    final c=api(MockClient((_)async=>http.Response(jsonEncode({'sandbox':true,'workspaces':[{'id':workspaceId,'kind':'WAKALA','display_name':'Example'}]}),200)));
    final rows=await c.workspaces();
    expect(rows.single.id,workspaceId);
    expect(rows.single.kind,OperationsKind.wakala);
  });
  test('session enrollment and revocation use authenticated explicit routes',()async{
    var calls=0;
    final c=api(MockClient((r)async{
      calls++;
      expect(r.headers['authorization'],'Bearer synthetic-session');
      if(calls==1){
        expect(r.url.path,'/v1/session/enroll');
        expect(jsonDecode(r.body),{'platform':'ANDROID'});
      }else{
        expect(r.url.path,'/v1/sessions/$accountId/revoke');
        expect(jsonDecode(r.body),{'confirmed':true});
      }
      expect(r.method,'POST');
      return http.Response('{"sandbox":true}',200);
    }));
    await c.enrollSession(SamplePlatform.android);
    await c.revokeSession(accountId);
    expect(calls,2);
  });
  test('session status and device list require authenticated GET',()async{
    final paths=<String>[];
    final c=api(MockClient((r)async{
      expect(r.method,'GET');
      expect(r.headers['authorization'],'Bearer synthetic-session');
      paths.add(r.url.path);
      return http.Response('{"sandbox":true}',200);
    }));
    await c.sessionStatus();
    await c.deviceSessions();
    expect(paths,['/v1/session','/v1/sessions']);
  });

}
