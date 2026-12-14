import 'package:flutter/foundation.dart';
import 'api.dart';

String _text(Map<String,dynamic> row,String key) {
  final value=row[key];
  if(value is! String||value.trim().isEmpty)throw const FormatException('Missing field');
  return value;
}
BigInt _money(Map<String,dynamic> row,String key,{bool signed=false}) {
  final raw=_text(row,key);
  if(!RegExp(signed?r'^-?[0-9]{1,30}$':r'^[0-9]{1,30}$').hasMatch(raw)) {
    throw const FormatException('Invalid minor-unit amount');
  }
  return BigInt.parse(raw);
}
List<Map<String,dynamic>> _rows(Map<String,dynamic> row,String key) {
  final value=row[key];
  if(value is! List)throw const FormatException('Invalid list');
  return value.map((entry)=>Map<String,dynamic>.from(entry as Map)).toList(growable:false);
}
String _enum(Map<String,dynamic> row,String key,Set<String> allowed) {
  final value=_text(row,key);
  if(!allowed.contains(value))throw const FormatException('Invalid record state');
  return value;
}
void _currency(Map<String,dynamic> row) {
  if(row['currency']!='TZS')throw const FormatException('Unexpected currency');
}

/// Exact minor-unit display; never round large balances through double.
String displayTzs(BigInt minor) {
  final digits=minor.abs().toString().padLeft(3,'0');
  final whole=digits.substring(0,digits.length-2);
  final out=StringBuffer(minor.isNegative?'-TZS ':'TZS ');
  for(var i=0;i<whole.length;i++){
    if(i>0&&(whole.length-i)%3==0)out.write(',');
    out.write(whole[i]);
  }
  final fraction=digits.substring(digits.length-2);
  if(fraction!='00')out.write('.'+fraction);
  return out.toString();
}

class ConnectedAccount {
  ConnectedAccount.fromJson(Map<String,dynamic> row,{required bool agency})
    : id=OperationsApi.requireUuid(_text(row,'id')),
      provider=_text(row,'provider'),reference=_text(row,'sample_ref'),
      active=_enum(row,'state',{'SAMPLE_ACTIVE','DISCONNECTED'})=='SAMPLE_ACTIVE',
      floatMinor=agency?_money(row,'floatMinor'):null;
  final String id,provider,reference;
  final bool active;
  final BigInt? floatMinor;
}
class ConnectedActivity {
  ConnectedActivity.fromJson(Map<String,dynamic> row,{required bool agency})
    : id=OperationsApi.requireUuid(_text(row,'id')),
      kind=agency?_enum(row,'service',{'CASH_IN','CASH_OUT','SEND','ELECTRICITY','SCHOOL','BILL','AIRTIME','REFILL'})
        :_enum(row,'kind',{'COLLECTION','QR'}),
      state=agency?_enum(row,'state',{'AWAITING_PROVIDER','AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED','SIMULATED_FAILED'})
        :_enum(row,'state',{'CREATED','AWAITING_PROVIDER','SIMULATED_CONFIRMED','SIMULATED_FAILED','EXPIRED'}),
      description=_text(row,agency?'reference':'description'),
      amountMinor=_money(row,'amountMinor'),
      outcome=agency||row['financialOutcome']==null?null:_enum(row,'financialOutcome',
        {'AWAITING_SETTLEMENT','SIMULATED_SETTLED','SIMULATED_REFUNDED'}) {
    _currency(row);
    if(row['sandbox']!=true||amountMinor<=BigInt.zero)throw const FormatException('Invalid sample record');
  }
  final String id,kind,state,description;
  final BigInt amountMinor;
  final String? outcome;
}
class CashCountSnapshot {
  CashCountSnapshot.fromJson(Map<String,dynamic> row)
    : countedMinor=_money(row,'countedMinor'),expectedMinor=_money(row,'expectedMinor'),
      differenceMinor=_money(row,'differenceMinor',signed:true),
      recordedAt=DateTime.parse(_text(row,'createdAt')) {
    if(row['sandbox']!=true||differenceMinor!=countedMinor-expectedMinor)throw const FormatException('Invalid cash count');
  }
  final BigInt countedMinor,expectedMinor,differenceMinor;
  final DateTime recordedAt;
}

class ConnectedSnapshot {
  ConnectedSnapshot._(this.scope,this.accounts,this.activity,this.totals,this.cashCount)
    : fetchedAt=DateTime.now();
  final OperationsScope scope;
  final List<ConnectedAccount> accounts;
  final List<ConnectedActivity> activity;
  final Map<String,BigInt> totals;
  final CashCountSnapshot? cashCount;
  final DateTime fetchedAt;
  static Future<ConnectedSnapshot> fetch(OperationsApi api,OperationsScope scope) async {
    final agency=scope.kind==OperationsKind.wakala;
    if(agency) {
      final data=await Future.wait([api.agencyPosition(scope),api.agencyOperations(scope)]);
      final position=data[0];
      _currency(position);
      final accounts=_rows(position,'accounts').map((r)=>ConnectedAccount.fromJson(r,agency:true)).toList();
      final records=_rows(data[1],'operations').map((r)=>ConnectedActivity.fromJson(r,agency:true)).toList();
      final count=position['lastCashCount'];
      return ConnectedSnapshot._(scope,List.unmodifiable(accounts),List.unmodifiable(records),Map.unmodifiable({
        'Physical cash':_money(position,'cashMinor'),
        'Sample funding reserve':_money(position,'reserveMinor'),
        'Connected account float (sum)':accounts.where((a)=>a.active).fold<BigInt>(BigInt.zero,(sum,a)=>sum+a.floatMinor!),
      }),count==null?null:CashCountSnapshot.fromJson(Map<String,dynamic>.from(count as Map)));
    }
    final data=await Future.wait([api.accounts(scope),api.businessSummary(scope),api.businessCollections(scope)]);
    final accounts=_rows(data[0],'accounts').map((r)=>ConnectedAccount.fromJson(r,agency:false)).toList();
    final summary=data[1];
    _currency(summary);
    final records=_rows(data[2],'requests').map((r)=>ConnectedActivity.fromJson(r,agency:false)).toList();
    final gross=_money(summary,'grossMinor'),refund=_money(summary,'refundMinor'),
      net=_money(summary,'netMinor'),settled=_money(summary,'settledMinor'),waiting=_money(summary,'awaitingSettlementMinor');
    if(gross-refund!=net||settled+waiting!=net)throw const FormatException('Invalid business totals');
    return ConnectedSnapshot._(scope,List.unmodifiable(accounts),List.unmodifiable(records),Map.unmodifiable({
      'Gross collections':gross,'Refunds':refund,'Net collections':net,
      'Settled':settled,'Awaiting settlement':waiting,
    }),null);
  }
}

/// Read-only server dashboard. No cache is retained after failed authorization,
/// failed refresh, or workspace switch. Recreate on identity changes.
class ConnectedDashboardController extends ChangeNotifier {
  ConnectedDashboardController(this.api);
  final OperationsApi api;
  List<OperationsScope> scopes=const [];
  ConnectedSnapshot? snapshot;
  ApiFailure? failure;
  bool loading=false;
  String? _selectedId;
  int _generation=0;
  bool _disposed=false;

  Future<void> load({String? workspaceId}) async {
    if(_disposed)return;
    final generation=++_generation;
    final requested=workspaceId??_selectedId;
    snapshot=null;
    scopes=const [];
    failure=null;
    loading=true;
    notifyListeners();
    try {
      final found=await api.workspaces();
      if(_disposed||generation!=_generation)return;
      if(found.map((s)=>s.id).toSet().length!=found.length)throw const FormatException('Duplicate scope');
      if(found.isEmpty){
        _selectedId=null;
      }else{
        final scope=requested==null?found.first:found.firstWhere((s)=>s.id==requested,
          orElse:()=>throw const OperationsApiException(ApiFailure.sessionRequired));
        final next=await ConnectedSnapshot.fetch(api,scope);
        if(_disposed||generation!=_generation)return;
        _selectedId=scope.id;
        snapshot=next;
      }
      scopes=List.unmodifiable(found);
    }on OperationsApiException catch(e){
      if(_disposed||generation!=_generation)return;
      failure=e.kind;
      if(e.kind==ApiFailure.sessionRequired)_selectedId=null;
    }catch(_){
      if(_disposed||generation!=_generation)return;
      failure=ApiFailure.invalidResponse;
    }finally{
      if(!_disposed&&generation==_generation){
        loading=false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose(){
    _disposed=true;
    _generation++;
    snapshot=null;
    scopes=const [];
    super.dispose();
  }
}
