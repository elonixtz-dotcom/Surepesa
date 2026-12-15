/// In-memory, synthetic operations only. No provider calls or actual financial ledger.
import 'commission_reporting.dart';
import 'connectivity.dart';
import 'provider_connection.dart';
enum Service {
  cashIn('Cash in'), cashOut('Cash out'), send('Send money'),
  electricity('Electricity'), school('School fees'), bill('Bill payment'),
  airtime('Airtime'), refill('Get float'), collection('Accept payment'),
  qr('QR payment'),
  external('External collection');
  const Service(this.label);
  final String label;
  bool get business => [collection,qr,external].contains(this);
  bool get checkout => [collection,qr].contains(this);
  bool get supportsUssd=>this!=qr&&this!=external;
}

enum PreviewStatus { created, pending, confirmed, completed, failed }
enum WorkspaceType { business, wakala, both }

class SampleAccount {
  SampleAccount(this.id,this.provider,this.label,this.balance,{this.connected=true,this.newAgency=false});
  final String id, provider, label;
  final bool newAgency;
  int balance;
  bool connected;
  SampleProviderSnapshot? providerSnapshot;
  int _authorizationGeneration = 0;
  bool _recoveryPending = false;
  bool get recoveryPending => _recoveryPending;
}

class PreviewEntry {
  PreviewEntry(this.id,this.service,this.accountId,this.provider,this.amount,this.reference,
    {required this.status,this.payerMethod,this.customerRef,required this.createdVia}):lastChannel=createdVia;
  final String id, accountId, provider, reference;
  final Service service;
  final int amount;
  final TransactionChannel createdVia;
  TransactionChannel lastChannel;
  final DateTime createdAt = DateTime.now();
  PreviewStatus status;
  String? payerMethod;
  final String? customerRef;
  bool settled = false;
  bool refunded = false;
  int? _commissionTzs;
  bool get open => status == PreviewStatus.created || status == PreviewStatus.pending || status == PreviewStatus.confirmed;
}

/// Each instance belongs to exactly one workspace; balances and records never cross scopes.
class OperationsPreview {
  OperationsPreview({this.wakala=true,this.outletKey}) : accounts = outletKey!=null ? <SampleAccount>[] : wakala ? [
    SampleAccount('WK-01','M-Pesa','Agency line •4521',950000),
    SampleAccount('WK-02','Mixx by Yas','Agency line •6102',80000),
    SampleAccount('WK-03','Airtel Money','Agency line •7814',620000),
    SampleAccount('WK-04','HaloPesa','Agency line •9012',350000),
    SampleAccount('WK-05','CRDB','Agency account •3815',450000,connected:false),
    SampleAccount('WK-06','NBC','Agency account •2841',0,connected:false),
    SampleAccount('WK-07','M-Pesa','Second agency line •9032',0,connected:false),
  ] : [
    SampleAccount('BZ-01','M-Pesa','Collection account •1248',0),
    SampleAccount('BZ-02','Mixx by Yas','Collection account •1824',0),
    SampleAccount('BZ-03','Airtel Money','Collection account •7741',0),
    SampleAccount('BZ-04','CRDB','Settlement account •5102',0),
    SampleAccount('BZ-05','Selcom','Gateway merchant •4208',0),
    SampleAccount('BZ-06','NBC','Settlement account •8743',0,connected:false),
    SampleAccount('BZ-07','HaloPesa','Collection account •7825',0,connected:false),
  ] {
    if(outletKey!=null){
      if(!wakala||!RegExp(r'^OUT-[0-9]{1,6}$').hasMatch(outletKey!))throw ArgumentError('Invalid local outlet scope');
      cash=0;refillReserve=0;
    }
  }
  final bool wakala;
  final String? outletKey;
  final List<SampleAccount> accounts;
  String get _accountPrefix=>wakala?(outletKey==null?'WK':'WK-$outletKey'):'BZ';
  static const providers = ['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom'];
  static const paymentMethods = ['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','Bank payment','Card payment'];
  static const refillSources = ['Sample super-agent','Sample bank funding','Sample float supplier'];
  SampleEnvironment environment=SampleEnvironment.withBundle;
  TransactionChannel? get channel=>environment.channel;
  bool get online=>channel!=null;
  bool get dataAvailable=>channel?.carriesHttps??false;
  bool supports(Service service)=>online&&(dataAvailable||service.supportsUssd);
  bool requiresBankDevice(SampleAccount a)=>wakala&&isAgencyBank(a.provider);
  bool canUseAccount(SampleAccount a,Service service){
    if(!accounts.contains(a)||!a.connected||!supports(service))return false;
    if(!requiresBankDevice(a))return true;
    return a.providerSnapshot?.bankDeviceActivated==true&&dataAvailable&&
      const [Service.cashIn,Service.cashOut,Service.send,Service.electricity,Service.school,Service.bill].contains(service);
  }
  List<String> get availablePayerMethods=>dataAvailable?paymentMethods:
    paymentMethods.where((m)=>m!='Card payment').toList(growable:false);
  final Map<String,PreviewEntry> _requestEntries={};
  void _requireOnline(){
    if(!online)throw StateError('No transaction route. Reconnect and review status.');
  }
  void _requireData(){
    _requireOnline();
    if(!dataAvailable)throw StateError('This action needs data. Supported USSD sample operations remain available.');
  }
  void _requireService(Service service){
    _requireOnline();
    if(!supports(service))throw StateError('This service needs a data connection.');
  }
  int cash = 1200000;
  int refillReserve = 1000000;
  final List<PreviewEntry> entries = [];
  final Set<String> _externalRefs = {};
  int _next = 1;
  int _nextAccount = 8;
  Iterable<SampleAccount> get connected => accounts.where((a)=>a.connected);
  SampleAccount account(String id) => accounts.firstWhere((a)=>a.id==id);
  int get totalFloat => wakala ? connected.fold(0,(sum,a)=>sum+a.balance) : 0;
  int get collected => entries.where((e)=>e.service.business && e.status==PreviewStatus.completed).fold(0,(sum,e)=>sum+e.amount);
  int get refundedTotal => entries.where((e)=>e.service.business && e.refunded).fold(0,(sum,e)=>sum+e.amount);
  int get settledTotal => entries.where((e)=>e.service.business && e.settled && !e.refunded).fold(0,(sum,e)=>sum+e.amount);
  int get netCollections => collected-refundedTotal;
  int get awaitingSettlement => netCollections-settledTotal;
  // Counts recorded in the current session; never alter the expected cash automatically.
  int? countedCash;
  int? get cashDifference => countedCash == null ? null : countedCash!-cash;
  void recordCashCount(int amount) {
    _requireOnline();
    if (!wakala || amount<0 || amount>1000000000 || unresolved) throw StateError('Resolve open agency activity and enter a valid sample cash count.');
    countedCash=amount;
  }
  void settleSample(PreviewEntry e) {
    _requireOnline();
    if (wakala || !entries.contains(e) || !e.service.business || e.status!=PreviewStatus.completed || e.refunded || e.settled) throw StateError('Only an eligible confirmed collection can settle once.');
    e.settled=true;
    e.lastChannel=channel!;
  }
  void refundSample(PreviewEntry e) {
    _requireOnline();
    if (wakala || !entries.contains(e) || !e.service.business || e.status!=PreviewStatus.completed || e.refunded || e.settled) throw StateError('Only a confirmed, unsettled sample collection can be refunded once.');
    e.refunded=true;
    e.lastChannel=channel!;
  }
  int get pendingCount => entries.where((e)=>e.open).length;
  int get completedCount => entries.where((e)=>e.status==PreviewStatus.completed).length;
  int get failedCount => entries.where((e)=>e.status==PreviewStatus.failed).length;
  bool get unresolved => pendingCount > 0;
  int collectionFor(String accountId) => entries.where((e)=>e.accountId==accountId && e.service.business && e.status==PreviewStatus.completed).fold(0,(sum,e)=>sum+e.amount);
  int get agencyVolume => entries.where((e)=>!e.service.business && e.service!=Service.refill && e.status==PreviewStatus.completed).fold(0,(sum,e)=>sum+e.amount);

  CommissionReport get commissionReport => CommissionReport(_commissionRecords());

  Iterable<CommissionRecord> _commissionRecords() sync* {
    if (!wakala) return;
    final outletId = outletKey ?? 'MAIN';
    for (final account in connected) {
      final snapshot = account.providerSnapshot;
      if (snapshot == null) continue;
      for (final record in snapshot.history) {
        yield CommissionRecord(
          source: CommissionSource.imported,
          outletId: outletId,
          accountId: account.id,
          provider: account.provider,
          reference: record.reference,
          amountTzs: record.commissionTzs,
        );
      }
    }
    for (final entry in entries) {
      if (entry.status != PreviewStatus.completed ||
          entry.service.business || entry.service == Service.refill) {
        continue;
      }
      yield CommissionRecord(
        source: CommissionSource.currentSession,
        outletId: outletId,
        accountId: entry.accountId,
        provider: entry.provider,
        reference: entry.id,
        amountTzs: entry._commissionTzs,
      );
    }
  }

  // Generic fixture amounts exercise reported, zero, and absent fields.
  // They are independent of the provider, transaction value, and balances.
  int? _simulateCommission(Service service) => switch (service) {
    Service.cashIn || Service.cashOut => 75,
    Service.send => 0,
    _ => null,
  };

  void setConnected(String id,bool value) {
    _requireData();
    final a=account(id);
    if (entries.any((e)=>e.accountId==id && e.open)) throw StateError('Resolve pending activity for this account first.');
    if(value&&a.recoveryPending)throw StateError('Complete sample provider recovery before reconnecting.');
    if(value&&requiresBankDevice(a)&&a.providerSnapshot?.bankDeviceActivated!=true)throw StateError('Activate a test bank device first.');
    a.connected=value;
    if(!value)a.providerSnapshot=null;
  }

  /// Suspend one local account while a replacement sample authorization is pending.
  void beginSampleRecovery(String id) {
    _requireData();
    final a = account(id);
    if (!wakala || !a.connected) {
      throw StateError('Select a connected Wakala sample account.');
    }
    if (entries.any((e) => e.accountId == id && e.open)) {
      throw StateError('Resolve open activity on this account before recovery.');
    }
    a._authorizationGeneration++;
    a._recoveryPending = true;
    a.providerSnapshot = null;
    a.connected = false;
  }

  SampleProviderFixture providerFixture(SampleAccount a)=>SampleProviderFixture(
    accountId:a.id,provider:a.provider,label:a.label,wakala:wakala,floatTzs:wakala?a.balance:null,newAgency:a.newAgency,
    authorizationGeneration:a._authorizationGeneration);

  void connectVerifiedSample(String id,SampleProviderSnapshot snapshot){
    _requireData();
    final a=account(id);
    if(!snapshot.matches(accountId:id,provider:a.provider,wakala:wakala,
        authorizationGeneration:a._authorizationGeneration)||(requiresBankDevice(a)&&!snapshot.bankDeviceActivated)){
      throw StateError('Sample provider profile does not match the workspace account.');
    }
    if(entries.any((e)=>e.accountId==id&&e.open))throw StateError('Resolve pending activity first.');
    // Historical import does not reset balances or create transactions.
    a.providerSnapshot=snapshot;
    a.connected=true;
    a._recoveryPending=false;
  }

  SampleAccount sampleAccountCandidate(String provider,{bool newAgency=false}){
    _requireData();
    if(!providers.contains(provider)||(wakala&&provider=='Selcom'))throw StateError('Unsupported sample provider.');
    if(newAgency&&!wakala)throw StateError('Agency applications are Wakala-only.');
    return SampleAccount(_accountPrefix+'-'+_nextAccount.toString(),provider,(newAgency?'New sample agency ':'Sample account ')+_nextAccount.toString(),0,connected:false,newAgency:newAgency);
  }

  SampleAccount addVerifiedSampleAccount(SampleProviderSnapshot snapshot){
    final a=sampleAccountCandidate(snapshot.fixture.provider,newAgency:snapshot.fixture.newAgency);
    if(!snapshot.matches(accountId:a.id,provider:a.provider,wakala:wakala)||(requiresBankDevice(a)&&!snapshot.bankDeviceActivated)){
      throw StateError('Sample account authorization does not match this workspace.');
    }
    a.providerSnapshot=snapshot;
    a.connected=true;
    accounts.add(a);
    _nextAccount++;
    return a;
  }

  /// Fixture helper used by unit tests, not the interactive linking flow.
  SampleAccount addSampleAccount(String provider) {
    _requireData();
    if (!providers.contains(provider) || (wakala && (provider=='Selcom'||isAgencyBank(provider)))) throw StateError('Use the approved sample connection flow for this provider.');
    final n=_nextAccount++;
    final a=SampleAccount('$_accountPrefix-$n',provider,'Sample account $n',0);
    accounts.add(a);
    return a;
  }

  PreviewEntry start(Service service,String accountId,int amount,String reference,{String? payerMethod,String? requestKey,String? customerRef}) {
    _requireOnline();
    if(requestKey!=null){
      if(!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(requestKey))throw ArgumentError('Invalid sample request key');
      final previous=_requestEntries[requestKey];
      if(previous!=null){
        if(previous.service!=service||previous.accountId!=accountId||previous.amount!=amount||
          previous.reference!=reference.trim()||previous.customerRef!=customerRef||(service==Service.refill&&previous.payerMethod!=payerMethod)){
          throw StateError('Original request key has different arguments.');
        }
        return previous;
      }
    }
    _requireService(service);
    if (service.business==wakala) throw StateError('Service belongs to a different workspace.');
    final a=account(accountId);
    if (!canUseAccount(a,service)) throw StateError('Select an eligible connected sample account and route. Bank services require test device activation.');
    if (wakala && unresolved) throw StateError('Resolve the current agency operation first.');
    if (amount<100 || amount>10000000) throw StateError('Enter TZS 100 to 10,000,000.');
    if (reference.trim().isEmpty || reference.length>40) throw StateError('Enter a sample reference.');
    if(customerRef!=null&&!RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(customerRef))throw StateError('Use a synthetic customer reference.');
    if (service==Service.cashOut && cash<amount) throw StateError('Insufficient physical cash.');
    if (service==Service.refill && (refillReserve<amount || !refillSources.contains(payerMethod))) throw StateError('Select a sample supplier and available funding reserve.');
    if (wakala && service!=Service.cashOut && service!=Service.refill && a.balance<amount) throw StateError('Insufficient electronic float.');
    if (service==Service.external) throw StateError('External collections require a distinct sample provider event.');
    final e=PreviewEntry('TEST-$_accountPrefix-${_next++}',service,accountId,a.provider,amount,reference.trim(),
      status:service.checkout?PreviewStatus.created:PreviewStatus.pending,payerMethod:payerMethod,customerRef:customerRef,createdVia:channel!);
    entries.insert(0,e);
    if(requestKey!=null)_requestEntries[requestKey]=e;
    return e;
  }

  void beginCheckout(PreviewEntry e,String method) {
    _requireService(e.service);
    if (!entries.contains(e) || !e.service.checkout || e.status!=PreviewStatus.created) throw StateError('Checkout is no longer available.');
    if (!availablePayerMethods.contains(method)) throw StateError('Unsupported customer payment method.');
    if (!account(e.accountId).connected) throw StateError('Receiving account is not connected.');
    e.payerMethod=method;
    e.status=PreviewStatus.pending;
    e.lastChannel=channel!;
  }

  /// Explicit simulated event; replay of a provider-scoped reference never adds revenue twice.
  bool recordExternalSample(String accountId,int amount,String reference) {
    _requireData();
    if (wakala) throw StateError('This is a business collection sample.');
    final a=account(accountId);
    if (!a.connected || amount<100 || amount>10000000 || reference.trim().isEmpty || reference.length>40) throw StateError('Invalid sample event.');
    final key='${a.provider}:${reference.trim()}';
    if (!_externalRefs.add(key)) return false;
    entries.insert(0,PreviewEntry('TEST-BZ-${_next++}',Service.external,accountId,a.provider,amount,reference.trim(),status:PreviewStatus.completed,payerMethod:a.provider,createdVia:channel!));
    return true;
  }

  void resolve(PreviewEntry e,bool success) {
    _requireOnline();
    if (!entries.contains(e) || e.status!=PreviewStatus.pending) return;
    final a=account(e.accountId);
    if(requiresBankDevice(a)&&!canUseAccount(a,e.service))throw StateError('Bank device or data route unavailable. Review the original instruction.');
    if (!success) { e.status=PreviewStatus.failed; e.lastChannel=channel!; return; }
    if (!a.connected) throw StateError('Account disconnected.');
    if (e.service.business) {
      // Collection reporting only: never increases an internal wallet or agent float.
    } else if (e.service==Service.cashOut) {
      a.balance+=e.amount;
      countedCash=null;
      e._commissionTzs = _simulateCommission(e.service);
      e.status=PreviewStatus.confirmed;
      e.lastChannel=channel!;
      return;
    } else if (e.service==Service.refill) {
      if(refillReserve<e.amount) throw StateError('Insufficient sample reserve.');
      refillReserve-=e.amount;
      a.balance+=e.amount;
    } else {
      if(a.balance<e.amount) throw StateError('Insufficient sample float.');
      a.balance-=e.amount;
      cash+=e.amount;
      countedCash=null;
      e._commissionTzs = _simulateCommission(e.service);
    }
    e.status=PreviewStatus.completed;
    e.lastChannel=channel!;
  }

  void recordCash(PreviewEntry e) {
    _requireOnline();
    if (!entries.contains(e) || e.service!=Service.cashOut || e.status!=PreviewStatus.confirmed) return;
    final a=account(e.accountId);
    if(requiresBankDevice(a)&&!canUseAccount(a,e.service))throw StateError('Bank device or data route unavailable.');
    if (cash<e.amount) throw StateError('Cash shortage.');
    cash-=e.amount;
    countedCash=null;
    e.status=PreviewStatus.completed;
    e.lastChannel=channel!;
  }
}
