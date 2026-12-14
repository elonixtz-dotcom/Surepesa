import 'dart:math';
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
      checkoutUri=agency||row['checkoutUrl']==null?null:Uri.parse(_text(row,'checkoutUrl')),
      amountMinor=_money(row,'amountMinor'),
      outcome=agency||row['financialOutcome']==null?null:_enum(row,'financialOutcome',
        {'AWAITING_SETTLEMENT','SIMULATED_SETTLED','SIMULATED_REFUNDED'}) {
    _currency(row);
    if(row['sandbox']!=true||amountMinor<=BigInt.zero)throw const FormatException('Invalid sample record');
  }
  final String id,kind,state,description;
  final BigInt amountMinor;
  final String? outcome;
  final Uri? checkoutUri;
  bool get agencyOpen=>state=='AWAITING_PROVIDER'||state=='AWAITING_CASH_HANDOVER';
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

/// Server receipt for an accepted sample action, not evidence of real payment.
class RecoveryReceipt {
  RecoveryReceipt.fromJson(Map<String,dynamic> row)
    :id=OperationsApi.requireUuid(_text(row,'id')),
      workspaceId=OperationsApi.requireUuid(_text(row,'workspaceId')),
      recordId=OperationsApi.requireUuid(_text(row,'recordId')),
      key=_text(row,'requestKey'),
      action=_enum(row,'action',{'AGENCY_CREATE','AGENCY_SIMULATE','AGENCY_HANDOVER','CASH_COUNT','COLLECTION_CREATE','COLLECTION_SIMULATE','COLLECTION_OUTCOME'}),
      state=_enum(row,'state',{'AWAITING_PROVIDER','AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED','SIMULATED_FAILED','CREATED','EXPIRED','SIMULATED_CONFIRMED','SIMULATED_SETTLED','SIMULATED_REFUNDED','COUNT_RECORDED'}),
      amountMinor=row['amountMinor']==null?null:_money(row,'amountMinor'),
      committedAt=DateTime.parse(_text(row,'committedAt')){
    if(row['acknowledged']!=false||!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(key))throw const FormatException('Invalid recovery receipt');
  }
  final String id,workspaceId,recordId,key,action,state;
  final BigInt? amountMinor;
  final DateTime committedAt;
}

/// Immutable, session-local retry envelope. The original body and idempotency
/// key are captured once. Never persist checkout tokens or credentials here.
class _PendingAction {
  _PendingAction(this.scopeId,this.label,this.send,{this.key});
  final String scopeId,label;
  final String? key;
  final Future<Map<String,dynamic>> Function() send;
}

/// Server-backed sandbox dashboard. Only the current authorized snapshot can
/// initiate an action. Unknown outcomes block new writes for this session until
/// a successful server refresh and an explicit replay of the same action.

class ConnectedDashboardController extends ChangeNotifier {
  ConnectedDashboardController(this.api);
  final OperationsApi api;
  List<OperationsScope> scopes=const [];
  ConnectedSnapshot? snapshot;
  ApiFailure? failure;
  bool loading=false;
  bool submitting=false;
  String? notice;
  _PendingAction? _pending;
  RecoveryReceipt? recovery;
  bool get outcomeUncertain=>_pending!=null;
  bool get canWrite=>!_disposed&&!loading&&!submitting&&_pending==null&&recovery==null&&snapshot!=null;
  bool get canRetry=>!_disposed&&!loading&&!submitting&&_pending!=null&&recovery==null&&snapshot?.scope.id==_pending!.scopeId&&failure==null;
  bool get canAcknowledge=>!_disposed&&!loading&&!submitting&&recovery!=null&&snapshot?.scope.id==recovery!.workspaceId&&failure==null;
  String? _selectedId;
  int _generation=0;
  bool _disposed=false;

  Future<void> load({String? workspaceId}) async {
    if(_disposed||submitting)return;
    if(recovery!=null&&workspaceId!=null&&workspaceId!=recovery!.workspaceId)return;
    if(recovery==null&&_pending!=null&&workspaceId!=null&&workspaceId!=_pending!.scopeId)return;
    final generation=++_generation;
    final requested=_pending?.scopeId??workspaceId??_selectedId;
    recovery=null;
    snapshot=null;
    scopes=const [];
    failure=null;
    loading=true;
    notifyListeners();
    try {
      final found=await api.workspaces();
      if(_disposed||generation!=_generation)return;
      final response=await api.pendingRecovery();
      if(_disposed||generation!=_generation)return;
      if(!response.containsKey('receipt'))throw const FormatException('Recovery status missing');
      final raw=response['receipt'];
      final receipt=raw==null?null:RecoveryReceipt.fromJson(Map<String,dynamic>.from(raw as Map));
      final target=receipt?.workspaceId??requested;
      if(receipt!=null&&!found.any((s)=>s.id==receipt.workspaceId))throw const FormatException('Unknown receipt workspace');
      if(found.map((s)=>s.id).toSet().length!=found.length)throw const FormatException('Duplicate scope');
      if(found.isEmpty){
        _selectedId=null;
      }else{
        final scope=target==null?found.first:found.firstWhere((s)=>s.id==target,
          orElse:()=>throw const OperationsApiException(ApiFailure.sessionRequired));
        final next=await ConnectedSnapshot.fetch(api,scope);
        if(_disposed||generation!=_generation)return;
        _selectedId=scope.id;
        snapshot=next;
      }
      recovery=receipt;
      if(receipt!=null&&_pending?.key==receipt.key){_pending=null;notice='The original sample action was committed. Review the recovered receipt before continuing.';}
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

  static String _key(){
    final random=Random.secure();
    return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  }

  void _validateSnapshot(ConnectedSnapshot current){
    if(!canWrite||!identical(snapshot,current))throw StateError('Refresh the current workspace before continuing.');
  }
  void _validateAccount(ConnectedSnapshot current,String accountId){
    if(!current.accounts.any((a)=>a.id==accountId&&a.active))throw StateError('Select an active sample account.');
  }
  void _validateRecord(ConnectedSnapshot current,ConnectedActivity record){
    if(!current.activity.contains(record))throw StateError('Refresh this sample record first.');
  }
  bool _hasAgencyOpen(ConnectedSnapshot current)=>current.scope.kind==OperationsKind.wakala&&current.activity.any((r)=>r.agencyOpen);

  Future<void> addSampleAccount(ConnectedSnapshot current,String provider){
    _validateSnapshot(current);
    final ref='SAMPLE-'+_key().substring(0,20);
    return _send(_PendingAction(current.scope.id,'Register sample account',
      ()=>api.addAccount(current.scope,provider,ref)));
  }
  Future<void> startAgency(ConnectedSnapshot current,String accountId,AgencyService service,int tzs){
    _validateSnapshot(current);
    _validateAccount(current,accountId);
    if(current.scope.kind!=OperationsKind.wakala||_hasAgencyOpen(current))throw StateError('Resolve pending agency activity first.');
    OperationsApi.amountMinor(tzs);
    final key=_key();
    final reference='SAMPLE-'+key.substring(0,20);
    return _send(_PendingAction(current.scope.id,'Create sample agency operation',
      ()=>api.startAgency(current.scope,accountId:accountId,service:service,tzs:tzs,reference:reference,key:key),key:key));
  }
  Future<void> createCollection(ConnectedSnapshot current,String accountId,CollectionKind kind,int tzs){
    _validateSnapshot(current);
    _validateAccount(current,accountId);
    if(current.scope.kind!=OperationsKind.business)throw StateError('Choose a Business workspace.');
    OperationsApi.amountMinor(tzs);
    final key=_key();
    final description='Sample sale '+key.substring(0,12);
    return _send(_PendingAction(current.scope.id,'Create sample collection',
      ()=>api.createCollection(current.scope,accountId:accountId,kind:kind,tzs:tzs,description:description,key:key),key:key));
  }
  Future<void> recordCashCount(ConnectedSnapshot current,int tzs){
    _validateSnapshot(current);
    if(current.scope.kind!=OperationsKind.wakala||_hasAgencyOpen(current))throw StateError('Resolve pending agency activity first.');
    OperationsApi.amountMinor(tzs,count:true);
    final key=_key();
    return _send(_PendingAction(current.scope.id,'Record sample cash count',
      ()=>api.cashCount(current.scope,tzs,key),key:key));
  }
  Future<void> chooseMethod(ConnectedSnapshot current,ConnectedActivity record,String method){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.business||record.state!='CREATED'||record.checkoutUri==null||
        record.checkoutUri!.pathSegments.length!=2||record.checkoutUri!.pathSegments.last.split('.').first!=record.id){
      throw StateError('This sample checkout is unavailable.');
    }
    final uri=record.checkoutUri!;
    return _send(_PendingAction(current.scope.id,'Select sample payer method',
      ()=>api.chooseSampleMethod(uri,method)));
  }
  Future<void> simulateProvider(ConnectedSnapshot current,ConnectedActivity record,bool success){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(record.state!='AWAITING_PROVIDER')throw StateError('No pending sample provider response.');
    final key=_key();
    return _send(_PendingAction(current.scope.id,success?'Simulate provider confirmation':'Simulate provider failure',
      ()=>current.scope.kind==OperationsKind.wakala
        ?api.simulateAgency(current.scope,record.id,success,key:key):api.simulateCollection(current.scope,record.id,success,key:key),key:key));
  }
  Future<void> handover(ConnectedSnapshot current,ConnectedActivity record){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.wakala||record.kind!='CASH_OUT'||record.state!='AWAITING_CASH_HANDOVER'){
      throw StateError('Sample cash handover needs provider confirmation.');
    }
    final key=_key();
    return _send(_PendingAction(current.scope.id,'Record simulated cash handover',
      ()=>api.confirmSampleHandover(current.scope,record.id,key:key),key:key));
  }
  Future<void> financialOutcome(ConnectedSnapshot current,ConnectedActivity record,SampleFinancialOutcome outcome){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.business||record.state!='SIMULATED_CONFIRMED'||record.outcome!='AWAITING_SETTLEMENT'){
      throw StateError('Only confirmed, unsettled sample collections are eligible.');
    }
    final key=_key();
    return _send(_PendingAction(current.scope.id,'Simulate '+outcome.name,
      ()=>api.financialOutcome(current.scope,record.id,outcome,key:key),key:key));
  }

  Future<void> acknowledgeReceipt()async{
    if(!canAcknowledge)throw StateError('Refresh and review the original receipt first.');
    final receipt=recovery!;
    submitting=true;
    snapshot=null;
    notifyListeners();
    try{
      final response=await api.acknowledgeRecovery(receipt.id);
      final row=response['receipt'];
      if(row is! Map||row['id']!=receipt.id||row['acknowledged']!=true)throw const FormatException('Review not confirmed');
      if(!_disposed)notice='Sample receipt reviewed. Refreshing server records.';
    }catch(_){
      if(!_disposed)notice='Receipt review was not confirmed. Refresh server recovery status.';
    }finally{
      if(!_disposed){
        submitting=false;
        recovery=null;
        await load();
      }
    }
  }

  Future<void> retryOriginal() async {
    if(!canRetry)throw StateError('Refresh the original workspace first.');
    await _send(_pending!,replaying:true);
  }

  Future<void> _send(_PendingAction action,{bool replaying=false}) async {
    if(_disposed||submitting||loading)return;
    submitting=true;
    snapshot=null;
    failure=null;
    notice=null;
    notifyListeners();
    bool refresh=false;
    try{
      await action.send();
      if(_disposed)return;
      _pending=null;
      notice='Sandbox accepted: '+action.label+'. Review refreshed server records.';
      refresh=true;
    }on OperationsApiException catch(e){
      if(_disposed)return;
      if(replaying||e.kind==ApiFailure.outcomeUnknown){
        _pending=action;
        notice='Outcome not resolved. Refresh server records, then retry the exact original sample action. If it remains unresolved, contact the test administrator.';
      }else{
        _pending=null;
        notice=e.kind==ApiFailure.sessionRequired?'Sample session unavailable. Sign in again.':'Sample action rejected. No local balance was changed.';
        refresh=true;
      }
    }catch(_){
      if(_disposed)return;
      // Fail closed if a transport or unexpected error may have interrupted a write.
      _pending=action;
      notice='Sample action status unknown. Refresh before retrying the original action.';
    }finally{
      if(!_disposed){
        submitting=false;
        if(refresh){
          await load(workspaceId:action.scopeId);
        }else{
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose(){
    _disposed=true;
    _pending=null;
    recovery=null;
    notice=null;
    _generation++;
    snapshot=null;
    scopes=const [];
    super.dispose();
  }
}
).hasMatch(key))throw const FormatException('Invalid recovery receipt');
  }
  final String id,workspaceId,recordId,key,action,state;
  final BigInt? amountMinor;
  final DateTime committedAt;
}

/// Immutable, session-local retry envelope. The original body and idempotency
/// key are captured once. Never persist checkout tokens or credentials here.
class _PendingAction {
  _PendingAction(this.scopeId,this.label,this.send);
  final String scopeId,label;
  final Future<Map<String,dynamic>> Function() send;
}

/// Server-backed sandbox dashboard. Only the current authorized snapshot can
/// initiate an action. Unknown outcomes block new writes for this session until
/// a successful server refresh and an explicit replay of the same action.

class ConnectedDashboardController extends ChangeNotifier {
  ConnectedDashboardController(this.api);
  final OperationsApi api;
  List<OperationsScope> scopes=const [];
  ConnectedSnapshot? snapshot;
  ApiFailure? failure;
  bool loading=false;
  bool submitting=false;
  String? notice;
  _PendingAction? _pending;
  bool get outcomeUncertain=>_pending!=null;
  bool get canWrite=>!_disposed&&!loading&&!submitting&&_pending==null&&snapshot!=null;
  bool get canRetry=>!_disposed&&!loading&&!submitting&&_pending!=null&&snapshot?.scope.id==_pending!.scopeId&&failure==null;
  String? _selectedId;
  int _generation=0;
  bool _disposed=false;

  Future<void> load({String? workspaceId}) async {
    if(_disposed||submitting)return;
    if(_pending!=null&&workspaceId!=null&&workspaceId!=_pending!.scopeId)return;
    final generation=++_generation;
    final requested=_pending?.scopeId??workspaceId??_selectedId;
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

  static String _key(){
    final random=Random.secure();
    return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  }

  void _validateSnapshot(ConnectedSnapshot current){
    if(!canWrite||!identical(snapshot,current))throw StateError('Refresh the current workspace before continuing.');
  }
  void _validateAccount(ConnectedSnapshot current,String accountId){
    if(!current.accounts.any((a)=>a.id==accountId&&a.active))throw StateError('Select an active sample account.');
  }
  void _validateRecord(ConnectedSnapshot current,ConnectedActivity record){
    if(!current.activity.contains(record))throw StateError('Refresh this sample record first.');
  }
  bool _hasAgencyOpen(ConnectedSnapshot current)=>current.scope.kind==OperationsKind.wakala&&current.activity.any((r)=>r.agencyOpen);

  Future<void> addSampleAccount(ConnectedSnapshot current,String provider){
    _validateSnapshot(current);
    final ref='SAMPLE-'+_key().substring(0,20);
    return _send(_PendingAction(current.scope.id,'Register sample account',
      ()=>api.addAccount(current.scope,provider,ref)));
  }
  Future<void> startAgency(ConnectedSnapshot current,String accountId,AgencyService service,int tzs){
    _validateSnapshot(current);
    _validateAccount(current,accountId);
    if(current.scope.kind!=OperationsKind.wakala||_hasAgencyOpen(current))throw StateError('Resolve pending agency activity first.');
    OperationsApi.amountMinor(tzs);
    final key=_key();
    final reference='SAMPLE-'+key.substring(0,20);
    return _send(_PendingAction(current.scope.id,'Create sample agency operation',
      ()=>api.startAgency(current.scope,accountId:accountId,service:service,tzs:tzs,reference:reference,key:key)));
  }
  Future<void> createCollection(ConnectedSnapshot current,String accountId,CollectionKind kind,int tzs){
    _validateSnapshot(current);
    _validateAccount(current,accountId);
    if(current.scope.kind!=OperationsKind.business)throw StateError('Choose a Business workspace.');
    OperationsApi.amountMinor(tzs);
    final key=_key();
    final description='Sample sale '+key.substring(0,12);
    return _send(_PendingAction(current.scope.id,'Create sample collection',
      ()=>api.createCollection(current.scope,accountId:accountId,kind:kind,tzs:tzs,description:description,key:key)));
  }
  Future<void> recordCashCount(ConnectedSnapshot current,int tzs){
    _validateSnapshot(current);
    if(current.scope.kind!=OperationsKind.wakala||_hasAgencyOpen(current))throw StateError('Resolve pending agency activity first.');
    OperationsApi.amountMinor(tzs,count:true);
    final key=_key();
    return _send(_PendingAction(current.scope.id,'Record sample cash count',
      ()=>api.cashCount(current.scope,tzs,key)));
  }
  Future<void> chooseMethod(ConnectedSnapshot current,ConnectedActivity record,String method){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.business||record.state!='CREATED'||record.checkoutUri==null||
        record.checkoutUri!.pathSegments.length!=2||record.checkoutUri!.pathSegments.last.split('.').first!=record.id){
      throw StateError('This sample checkout is unavailable.');
    }
    final uri=record.checkoutUri!;
    return _send(_PendingAction(current.scope.id,'Select sample payer method',
      ()=>api.chooseSampleMethod(uri,method)));
  }
  Future<void> simulateProvider(ConnectedSnapshot current,ConnectedActivity record,bool success){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(record.state!='AWAITING_PROVIDER')throw StateError('No pending sample provider response.');
    return _send(_PendingAction(current.scope.id,success?'Simulate provider confirmation':'Simulate provider failure',
      ()=>current.scope.kind==OperationsKind.wakala
        ?api.simulateAgency(current.scope,record.id,success):api.simulateCollection(current.scope,record.id,success)));
  }
  Future<void> handover(ConnectedSnapshot current,ConnectedActivity record){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.wakala||record.kind!='CASH_OUT'||record.state!='AWAITING_CASH_HANDOVER'){
      throw StateError('Sample cash handover needs provider confirmation.');
    }
    return _send(_PendingAction(current.scope.id,'Record simulated cash handover',
      ()=>api.confirmSampleHandover(current.scope,record.id)));
  }
  Future<void> financialOutcome(ConnectedSnapshot current,ConnectedActivity record,SampleFinancialOutcome outcome){
    _validateSnapshot(current);
    _validateRecord(current,record);
    if(current.scope.kind!=OperationsKind.business||record.state!='SIMULATED_CONFIRMED'||record.outcome!='AWAITING_SETTLEMENT'){
      throw StateError('Only confirmed, unsettled sample collections are eligible.');
    }
    return _send(_PendingAction(current.scope.id,'Simulate '+outcome.name,
      ()=>api.financialOutcome(current.scope,record.id,outcome)));
  }

  Future<void> retryOriginal() async {
    if(!canRetry)throw StateError('Refresh the original workspace first.');
    await _send(_pending!,replaying:true);
  }

  Future<void> _send(_PendingAction action,{bool replaying=false}) async {
    if(_disposed||submitting||loading)return;
    submitting=true;
    snapshot=null;
    failure=null;
    notice=null;
    notifyListeners();
    bool refresh=false;
    try{
      await action.send();
      if(_disposed)return;
      _pending=null;
      notice='Sandbox accepted: '+action.label+'. Review refreshed server records.';
      refresh=true;
    }on OperationsApiException catch(e){
      if(_disposed)return;
      if(replaying||e.kind==ApiFailure.outcomeUnknown){
        _pending=action;
        notice='Outcome not resolved. Refresh server records, then retry the exact original sample action. If it remains unresolved, contact the test administrator.';
      }else{
        _pending=null;
        notice=e.kind==ApiFailure.sessionRequired?'Sample session unavailable. Sign in again.':'Sample action rejected. No local balance was changed.';
        refresh=true;
      }
    }catch(_){
      if(_disposed)return;
      // Fail closed if a transport or unexpected error may have interrupted a write.
      _pending=action;
      notice='Sample action status unknown. Refresh before retrying the original action.';
    }finally{
      if(!_disposed){
        submitting=false;
        if(refresh){
          await load(workspaceId:action.scopeId);
        }else{
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose(){
    _disposed=true;
    _pending=null;
    notice=null;
    _generation++;
    snapshot=null;
    scopes=const [];
    super.dispose();
  }
}
