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
      expect(r.url.path,'/v1/workspaces');
      return workspaces();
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
}
