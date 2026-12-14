import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surepesa/operations/api.dart';
import 'package:surepesa/operations/connected_dashboard.dart';

const wk='f596d700-5430-42a4-8e21-94de3ebd7245';
const bz='f596d700-5430-42a4-8e21-94de3ebd7246';
const acct='f596d700-5430-42a4-8e21-94de3ebd7247';
http.Response response(Map<String,dynamic> fields)=>http.Response(jsonEncode({'sandbox':true,...fields}),200);
http.Response workspaces()=>response({'workspaces':[
  {'id':wk,'kind':'WAKALA','display_name':'Sample Agent'},
  {'id':bz,'kind':'BUSINESS','display_name':'Sample Shop'},
]});
http.Response sample(String path) {
  if(path=='/v1/workspaces')return workspaces();
  if(path=='/v1/recovery')return response({'receipt':null});
  if(path=='/v1/workspaces/$wk/agency/position')return response({'currency':'TZS','cashMinor':'120000000','reserveMinor':'100000000','accounts':[
    {'id':acct,'provider':'M-Pesa','sample_ref':'SAMPLE-A','state':'SAMPLE_ACTIVE','floatMinor':'90000000'},
  ],'lastCashCount':null});
  if(path=='/v1/workspaces/$wk/agency/operations')return response({'operations':[]});
  if(path=='/v1/workspaces/$bz/accounts')return response({'accounts':[]});
  if(path=='/v1/workspaces/$bz/reports/summary')return response({'currency':'TZS','grossMinor':'1200000','refundMinor':'200000','netMinor':'1000000','settledMinor':'300000','awaitingSettlementMinor':'700000'});
  if(path=='/v1/workspaces/$bz/requests')return response({'requests':[]});
  throw StateError('Unexpected endpoint');
}
ConnectedDashboardController controller(Future<http.Response> Function(http.Request) handler)=>ConnectedDashboardController(
  OperationsApi(origin:Uri.parse('https://sandbox.example.test'),token:()async=>'sample-token',transport:MockClient(handler)));

void main(){
  test('exact minor-unit formatting, including negative differences',(){
    expect(displayTzs(BigInt.parse('120000000')),'TZS 1,200,000');
    expect(displayTzs(BigInt.from(-501)),'-TZS 5.01');
    expect(displayTzs(BigInt.parse('900719925474099300')),'TZS 9,007,199,254,740,993');
  });
  test('loads authorized scopes and switches without mixing balances',()async{
    final c=controller((r)async{
      expect(r.method,'GET');
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    expect(c.scopes.length,2);
    expect(c.snapshot!.scope.id,wk);
    expect(c.snapshot!.totals['Physical cash'],BigInt.from(120000000));
    expect(c.snapshot!.accounts.single.floatMinor,BigInt.from(90000000));
    final switching=c.load(workspaceId:bz);
    expect(c.snapshot,isNull);
    await switching;
    expect(c.snapshot!.scope.id,bz);
    expect(c.snapshot!.totals['Physical cash'],isNull);
    expect(c.snapshot!.totals['Net collections'],BigInt.from(1000000));
    expect(c.snapshot!.accounts,isEmpty);
  });
  test('authorization failure removes all previously displayed data',()async{
    var revoked=false;
    final c=controller((r)async=>revoked?http.Response('{}',401):sample(r.url.path));
    addTearDown(c.dispose);
    await c.load();
    expect(c.snapshot,isNotNull);
    revoked=true;
    await c.load();
    expect(c.snapshot,isNull);
    expect(c.scopes,isEmpty);
    expect(c.failure,ApiFailure.sessionRequired);
  });
  test('malformed amount does not silently become a zero balance',()async{
    final c=controller((r)async{
      if(r.url.path.endsWith('/position'))return response({'currency':'TZS','cashMinor':'invalid','reserveMinor':'100','accounts':[]});
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    expect(c.failure,ApiFailure.invalidResponse);
    expect(c.snapshot,isNull);
  });
  test('unknown workspace cannot request an unauthorized scoped endpoint',()async{
    final c=controller((r)async{
      expect(['/v1/workspaces','/v1/recovery'],contains(r.url.path));
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load(workspaceId:acct);
    expect(c.snapshot,isNull);
    expect(c.failure,ApiFailure.sessionRequired);
  });
  test('late response from previous scope cannot replace selected business',()async{
    final started=Completer<void>();
    final oldPosition=Completer<http.Response>();
    final c=controller((r)async{
      if(r.url.path.endsWith('/position')){
        if(!started.isCompleted)started.complete();
        return oldPosition.future;
      }
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    final first=c.load();
    await started.future;
    await c.load(workspaceId:bz);
    expect(c.snapshot!.scope.id,bz);
    oldPosition.complete(sample('/v1/workspaces/$wk/agency/position'));
    await first;
    expect(c.snapshot!.scope.id,bz);
  });
  test('network failure never falls back to local synthetic balances',()async{
    var offline=false;
    final c=controller((r)async{
      if(offline)throw StateError('offline');
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    offline=true;
    await c.load();
    expect(c.failure,ApiFailure.unavailable);
    expect(c.snapshot,isNull);
  });
  test('duplicate submission blocked; confirmed response reloads server',()async{
    var writes=0;
    final completion=Completer<http.Response>();
    final c=controller((r)async{
      if(r.method=='POST'){
        writes++;
        expect(r.url.path,'/v1/workspaces/$wk/agency/operations');
        expect(jsonDecode(r.body)['amountMinor'],'5000000');
        return completion.future;
      }
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    final s=c.snapshot!;
    final action=c.startAgency(s,acct,AgencyService.cashOut,50000);
    expect(c.submitting,true);
    expect(()=>c.startAgency(s,acct,AgencyService.cashOut,50000),throwsStateError);
    await c.load(workspaceId:bz);
    completion.complete(response({'state':'AWAITING_PROVIDER'}));
    await action;
    expect(writes,1);
    expect(c.snapshot!.scope.id,wk);
    expect(c.canWrite,true);
  });
  test('unknown outcome locks actions and explicit replay preserves exact body and key',()async{
    final bodies=<String>[],keys=<String?>[];
    final c=controller((r)async{
      if(r.method=='POST'){
        bodies.add(r.body);keys.add(r.headers['idempotency-key']);
        return bodies.length==1?http.Response('{}',503):response({'state':'AWAITING_PROVIDER'});
      }
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    await c.startAgency(c.snapshot!,acct,AgencyService.cashOut,50000);
    expect(c.outcomeUncertain,true);
    expect(c.snapshot,isNull);
    expect(c.canRetry,false);
    await expectLater(c.retryOriginal(),throwsStateError);
    await c.load(workspaceId:bz);
    expect(c.snapshot,isNull);
    await c.load();
    expect(c.snapshot!.scope.id,wk);
    expect(c.canRetry,true);
    expect(c.canWrite,false);
    expect(()=>c.startAgency(c.snapshot!,acct,AgencyService.cashIn,1000),throwsStateError);
    await c.retryOriginal();
    expect(bodies.length,2);
    expect(bodies[0],bodies[1]);
    expect(keys[0],isNotNull);
    expect(keys[0],keys[1]);
    expect(c.outcomeUncertain,false);
    expect(c.canWrite,true);
  });
  test('cash handover cannot be submitted before provider confirmation',()async{
    var writes=0;
    final c=controller((r)async{
      if(r.method=='POST')writes++;
      if(r.url.path.endsWith('/operations')){
        return response({'operations':[{'id':acct,'service':'CASH_OUT','state':'AWAITING_PROVIDER',
          'reference':'SAMPLE-X','amountMinor':'100000','currency':'TZS','sandbox':true}]});
      }
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    final s=c.snapshot!;
    expect(()=>c.handover(s,s.activity.single),throwsStateError);
    expect(()=>c.recordCashCount(s,100),throwsStateError);
    expect(writes,0);
  });
  test('definitive rejection refreshes without treating local balances as success',()async{
    final c=controller((r)async=>r.method=='POST'?http.Response('{}',409):sample(r.url.path));
    addTearDown(c.dispose);
    await c.load();
    await c.startAgency(c.snapshot!,acct,AgencyService.cashOut,50000);
    expect(c.outcomeUncertain,false);
    expect(c.notice,contains('rejected'));
    expect(c.snapshot!.totals['Physical cash'],BigInt.from(120000000));
  });
  test('failed authorization during recovery never permits retry in another workspace',()async{
    var revoked=false;
    final c=controller((r)async{
      if(r.method=='POST')return http.Response('{}',503);
      return revoked?http.Response('{}',401):sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    await c.startAgency(c.snapshot!,acct,AgencyService.cashOut,50000);
    revoked=true;
    await c.load();
    expect(c.outcomeUncertain,true);
    expect(c.canRetry,false);
    expect(c.snapshot,isNull);
    expect(c.failure,ApiFailure.sessionRequired);
  });

  test('new controller after lost response restores committed receipt across sessions and blocks new actions',()async{
    const receiptId='f596d700-5430-42a4-8e21-94de3ebd7248';
    final receipt={'id':receiptId,'workspaceId':wk,'recordId':acct,'requestKey':'sample-request-key-0001',
      'action':'AGENCY_CREATE','state':'AWAITING_PROVIDER','amountMinor':'5000000',
      'committedAt':'2026-12-14T18:00:00Z','acknowledged':false};
    var reviewed=false;
    var financialWrites=0;
    final c=controller((r)async{
      if(r.url.path=='/v1/recovery')return response({'receipt':reviewed?null:receipt});
      if(r.url.path=='/v1/recovery/$receiptId/acknowledge'){
        expect(r.method,'POST');
        expect(jsonDecode(r.body),{'confirmed':true});
        reviewed=true;
        return response({'receipt':{...receipt,'acknowledged':true}});
      }
      if(r.method=='POST')financialWrites++;
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load(workspaceId:bz);
    expect(c.snapshot!.scope.id,wk);
    expect(c.recovery!.id,receiptId);
    expect(c.canWrite,false);
    expect(c.canAcknowledge,true);
    expect(()=>c.startAgency(c.snapshot!,acct,AgencyService.cashOut,50000),throwsStateError);
    await c.load(workspaceId:bz);
    expect(c.snapshot!.scope.id,wk);
    await c.acknowledgeReceipt();
    expect(c.recovery,isNull);
    expect(c.canWrite,true);
    expect(financialWrites,0);
  });
  test('unknown write recovered from matching server receipt does not replay',()async{
    String? key;
    var writes=0;
    final c=controller((r)async{
      if(r.url.path=='/v1/recovery'){
        return response({'receipt':key==null?null:{
          'id':'f596d700-5430-42a4-8e21-94de3ebd7248','workspaceId':wk,'recordId':acct,
          'requestKey':key,'action':'AGENCY_CREATE','state':'AWAITING_PROVIDER','amountMinor':'5000000',
          'committedAt':'2026-12-14T18:00:00Z','acknowledged':false,
        }});
      }
      if(r.method=='POST'){writes++;key=r.headers['idempotency-key'];return http.Response('{}',503);}
      return sample(r.url.path);
    });
    addTearDown(c.dispose);
    await c.load();
    await c.startAgency(c.snapshot!,acct,AgencyService.cashOut,50000);
    expect(c.outcomeUncertain,true);
    await c.load();
    expect(c.recovery,isNotNull);
    expect(c.outcomeUncertain,false);
    expect(c.canRetry,false);
    expect(c.canWrite,false);
    expect(writes,1);
  });

}
