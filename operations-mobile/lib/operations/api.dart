import 'dart:convert';
import 'package:http/http.dart' as http;

/// Transport only. The host and token must come from approved sandbox configuration.
/// No production endpoint, stored credentials or automatic mutation retries.
typedef SandboxToken = Future<String?> Function();
enum ApiFailure { sessionRequired, invalidResponse, unavailable, outcomeUnknown, rejected }
enum OperationsKind { wakala, business }
enum AgencyService { cashIn, cashOut, send, electricity, school, bill, airtime, refill }
enum CollectionKind { collection, qr }
enum SampleFinancialOutcome { settled, refunded }
enum SampleConnectionOutcome { approved, pending, denied, unavailable }
enum SamplePlatform { web, android, ios, other }

class OperationsApiException implements Exception {
  const OperationsApiException(this.kind, {this.statusCode});
  final ApiFailure kind;
  final int? statusCode;
  @override
  String toString() => switch (kind) {
    ApiFailure.sessionRequired => 'A verified sandbox session is required.',
    ApiFailure.invalidResponse => 'The sandbox returned an invalid response.',
    ApiFailure.unavailable => 'Sandbox connection unavailable.',
    ApiFailure.outcomeUnknown => 'Outcome unknown. Refresh server status before retrying with the original request key.',
    ApiFailure.rejected => 'The sandbox rejected this request.',
  };
}

class OperationsScope {
  OperationsScope(this.id, this.kind, this.displayName) {
    OperationsApi.requireUuid(id);
    if (displayName.trim().isEmpty) throw const FormatException('Invalid workspace name');
  }
  final String id, displayName;
  final OperationsKind kind;
  factory OperationsScope.fromJson(Map<String, dynamic> json) {
    final kind = switch (json['kind']) {
      'WAKALA' => OperationsKind.wakala,
      'BUSINESS' => OperationsKind.business,
      _ => throw const FormatException('Invalid workspace kind'),
    };
    final id = json['id'], name = json['display_name'];
    if (id is! String || name is! String) throw const FormatException('Invalid workspace');
    return OperationsScope(id, kind, name);
  }
}

class OperationsApi {
  OperationsApi({required Uri origin, required SandboxToken token, required http.Client transport,
    this.timeout = const Duration(seconds: 12)})
    : _origin = _checkedOrigin(origin), _token = token, _transport = transport;
  final Uri _origin;
  final SandboxToken _token;
  final http.Client _transport;
  final Duration timeout;
  static final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  static final _key = RegExp(r'^[A-Za-z0-9_-]{16,128}$');
  static const _providers = ['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom'];
  static const _methods = ['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','Bank payment','Card payment'];
  static Uri _checkedOrigin(Uri uri) {
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') || uri.hasQuery || uri.hasFragment) {
      throw ArgumentError('Use an explicitly configured HTTPS sandbox origin');
    }
    return Uri.parse(uri.origin);
  }
  static String requireUuid(String id) {
    if (!_uuid.hasMatch(id)) throw ArgumentError('Invalid record ID');
    return id;
  }
  static String _requireKey(String key) {
    if (!_key.hasMatch(key)) throw ArgumentError('An original idempotency key is required');
    return key;
  }
  static String amountMinor(int tzs, {bool count = false}) {
    if (tzs < (count ? 0 : 100) || tzs > (count ? 1000000000 : 10000000)) {
      throw ArgumentError('Amount outside sandbox range');
    }
    return (tzs * 100).toString();
  }
  String _workspace(OperationsScope scope, [OperationsKind? kind]) {
    if (kind != null && scope.kind != kind) throw ArgumentError('Wrong workspace kind for operation');
    return '/v1/workspaces/' + requireUuid(scope.id);
  }
  String _agency(OperationsScope scope) => _workspace(scope,OperationsKind.wakala) + '/agency';
  String _business(OperationsScope scope) => _workspace(scope,OperationsKind.business);

  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, dynamic>? body, String? key, bool authenticated = true}) async {
    final mutates = method != 'GET';
    final request = http.Request(method, _origin.replace(path: path));
    request.followRedirects = false;
    request.maxRedirects = 0;
    request.headers['Accept'] = 'application/json';
    if (key != null) request.headers['Idempotency-Key'] = _requireKey(key);
    if (authenticated) {
      String? token;
      try {
        token = await _token().timeout(timeout);
      } catch (_) {
        throw const OperationsApiException(ApiFailure.sessionRequired);
      }
      if (token == null || token.isEmpty || token.length > 11990 ||
          RegExp(r'\s').hasMatch(token)) {
        throw const OperationsApiException(ApiFailure.sessionRequired);
      }
      request.headers['Authorization'] = 'Bearer $token';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    http.Response response;
    try {
      response = await (() async {
        final streamed = await _transport.send(request);
        return http.Response.fromStream(streamed);
      })().timeout(timeout);
    } catch (_) {
      throw OperationsApiException(mutates ? ApiFailure.outcomeUnknown : ApiFailure.unavailable);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw OperationsApiException(ApiFailure.sessionRequired, statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw OperationsApiException(
        mutates && (response.statusCode >= 500 || response.statusCode == 408 || response.statusCode == 429 ||
          (response.statusCode >= 300 && response.statusCode < 400))
          ? ApiFailure.outcomeUnknown : ApiFailure.rejected, statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['sandbox'] != true) throw const FormatException();
      return decoded;
    } catch (_) {
      throw OperationsApiException(mutates ? ApiFailure.outcomeUnknown : ApiFailure.invalidResponse);
    }
  }

  Future<Map<String,dynamic>> sessionStatus()=>_request('GET','/v1/session');
  Future<Map<String,dynamic>> enrollSession(SamplePlatform platform)=>
    _request('POST','/v1/session/enroll',body:{'platform':platform.name.toUpperCase()});
  Future<Map<String,dynamic>> deviceSessions()=>_request('GET','/v1/sessions');
  Future<Map<String,dynamic>> revokeSession(String id)=>
    _request('POST','/v1/sessions/'+requireUuid(id)+'/revoke',body:{'confirmed':true});

  Future<Map<String,dynamic>> pendingRecovery()=>_request('GET','/v1/recovery');
  Future<Map<String,dynamic>> acknowledgeRecovery(String id)=>
    _request('POST','/v1/recovery/'+requireUuid(id)+'/acknowledge',body:{'confirmed':true});

  Future<List<OperationsScope>> workspaces() async {
    final response = await _request('GET', '/v1/workspaces');
    try {
      final rows = response['workspaces'] as List;
      return rows.map((row) => OperationsScope.fromJson(Map<String,dynamic>.from(row as Map))).toList(growable: false);
    } catch (_) {
      throw const OperationsApiException(ApiFailure.invalidResponse);
    }
  }
  Future<Map<String,dynamic>> createWorkspace(OperationsKind kind, String name) =>
    _request('POST','/v1/workspaces',body:{'kind':kind==OperationsKind.wakala?'WAKALA':'BUSINESS','displayName':name.trim()});
  Future<Map<String,dynamic>> accounts(OperationsScope scope) =>
    _request('GET',_workspace(scope)+'/accounts');
  Future<Map<String,dynamic>> addAccount(OperationsScope scope,String provider,String sampleRef) {
    if (!_providers.contains(provider) || (scope.kind==OperationsKind.wakala && provider=='Selcom') ||
        !RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(sampleRef)) throw ArgumentError('Use a supported synthetic account');
    return _request('POST',_workspace(scope)+'/accounts',body:{'provider':provider,'sampleRef':sampleRef});
  }
  Future<Map<String,dynamic>> providerCatalog(OperationsScope scope)=>
    _request('GET',_workspace(scope)+'/provider-catalog');
  Future<Map<String,dynamic>> providerConnections(OperationsScope scope)=>
    _request('GET',_workspace(scope)+'/provider-connections');
  Future<Map<String,dynamic>> connectSampleProvider(OperationsScope scope,{required String provider,
    required String sampleRef,required SampleConnectionOutcome outcome,required String key,required bool confirmed}){
    if(!confirmed||!_providers.contains(provider)||(scope.kind==OperationsKind.wakala&&provider=='Selcom')||
      !RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(sampleRef)){
      throw ArgumentError('Explicit sample provider authorization required');
    }
    return _request('POST',_workspace(scope)+'/provider-connections',key:key,body:{
      'provider':provider,'sampleRef':sampleRef,'confirmed':confirmed,'sampleOutcome':outcome.name.toUpperCase(),
    });
  }
  Future<Map<String,dynamic>> bankDevices(OperationsScope scope)=>
    _request('GET',_workspace(scope,OperationsKind.wakala)+'/bank-devices');
  Future<Map<String,dynamic>> requestSampleBankDevice(OperationsScope scope,{required String provider,
    required String sampleRef,required SampleConnectionOutcome outcome,required String key,required bool confirmed}){
    if(!confirmed||!const ['NBC','CRDB','NMB'].contains(provider)||
      !RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(sampleRef)){
      throw ArgumentError('Explicit sample bank registration required');
    }
    return _request('POST',_workspace(scope,OperationsKind.wakala)+'/bank-devices',key:key,body:{
      'provider':provider,'sampleRef':sampleRef,'confirmed':confirmed,'sampleOutcome':outcome.name.toUpperCase(),
    });
  }
  Future<Map<String,dynamic>> activateSampleBankDevice(OperationsScope scope,String registrationId)=>
    _request('POST',_workspace(scope,OperationsKind.wakala)+'/bank-devices/'+requireUuid(registrationId)+'/activate',body:{'confirmed':true});
  Future<Map<String,dynamic>> revokeSampleBankDevice(OperationsScope scope,String registrationId)=>
    _request('POST',_workspace(scope,OperationsKind.wakala)+'/bank-devices/'+requireUuid(registrationId)+'/revoke',body:{'confirmed':true});
  Future<Map<String,dynamic>> providerProfile(OperationsScope scope,String accountId)=>
    _request('GET',_workspace(scope)+'/provider-connections/'+requireUuid(accountId));
  Future<Map<String,dynamic>> transactionStatus(OperationsScope scope,String id)=>
    _request('GET',_workspace(scope)+'/transaction-status/'+requireUuid(id));
  Future<Map<String,dynamic>> reconcileOriginal(OperationsScope scope,String key)=>
    _request('GET',_workspace(scope)+'/reconciliation/'+_requireKey(key));

  Future<Map<String,dynamic>> agencyPosition(OperationsScope scope) =>
    _request('GET',_agency(scope)+'/position');
  Future<Map<String,dynamic>> agencyOperations(OperationsScope scope) =>
    _request('GET',_agency(scope)+'/operations');
  Future<Map<String,dynamic>> startAgency(OperationsScope scope,{required String accountId,required AgencyService service,
    required int tzs,required String reference,required String key}) {
    if (!RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,40}$').hasMatch(reference)) throw ArgumentError('Use a synthetic reference');
    final code = switch(service) {
      AgencyService.cashIn=>'CASH_IN', AgencyService.cashOut=>'CASH_OUT', AgencyService.send=>'SEND',
      AgencyService.electricity=>'ELECTRICITY',AgencyService.school=>'SCHOOL',AgencyService.bill=>'BILL',
      AgencyService.airtime=>'AIRTIME',AgencyService.refill=>'REFILL',
    };
    return _request('POST',_agency(scope)+'/operations',key:key,body:{
      'accountId':requireUuid(accountId),'service':code,'amountMinor':amountMinor(tzs),'reference':reference,
    });
  }
  Future<Map<String,dynamic>> simulateAgency(OperationsScope scope,String id,bool success,{String? key}) =>
    _request('POST',_agency(scope)+'/operations/'+requireUuid(id)+'/simulate',key:key??'agency-simulate-$id-$success',body:{'success':success});
  Future<Map<String,dynamic>> confirmSampleHandover(OperationsScope scope,String id,{String? key}) =>
    _request('POST',_agency(scope)+'/operations/'+requireUuid(id)+'/handover',key:key??'agency-handover-$id',body:{'confirmed':true});
  Future<Map<String,dynamic>> cashCount(OperationsScope scope,int tzs,String key) =>
    _request('POST',_agency(scope)+'/cash-count',key:key,body:{'countedMinor':amountMinor(tzs,count:true)});
  Future<Map<String,dynamic>> businessCollections(OperationsScope scope) =>
    _request('GET',_business(scope)+'/requests');
  Future<Map<String,dynamic>> businessSummary(OperationsScope scope) =>
    _request('GET',_business(scope)+'/reports/summary');
  Future<Map<String,dynamic>> createCollection(OperationsScope scope,{required String accountId,required CollectionKind kind,
    required int tzs,required String description,required String key}) =>
    _request('POST',_business(scope)+'/requests',key:key,body:{
      'accountId':requireUuid(accountId),'kind':kind==CollectionKind.qr?'QR':'COLLECTION',
      'amountMinor':amountMinor(tzs),'description':description.trim(),
    });
  /// Never send the merchant bearer token to public sample checkout.
  Future<Map<String,dynamic>> chooseSampleMethod(Uri checkout,String method) {
    if (checkout.scheme != 'https' || checkout.origin != _origin.origin || checkout.userInfo.isNotEmpty ||
        checkout.hasQuery || checkout.hasFragment || checkout.pathSegments.length!=2 ||
        checkout.pathSegments.first!='checkout' ||
        !RegExp(r'^[0-9a-fA-F-]{36}\.[A-Za-z0-9_-]{43}$').hasMatch(checkout.pathSegments.last) ||
        !_methods.contains(method)) throw ArgumentError('Invalid sandbox checkout');
    requireUuid(checkout.pathSegments.last.split('.').first);
    return _request('POST',checkout.path,authenticated:false,body:{'method':method});
  }
  Future<Map<String,dynamic>> simulateCollection(OperationsScope scope,String id,bool success,{String? key}) =>
    _request('POST',_business(scope)+'/requests/'+requireUuid(id)+'/simulate',key:key??'collection-simulate-$id-$success',body:{'success':success});
  Future<Map<String,dynamic>> financialOutcome(OperationsScope scope,String id,SampleFinancialOutcome outcome,{String? key}) =>
    _request('POST',_business(scope)+'/requests/'+requireUuid(id)+'/financial-outcome',key:key??'collection-outcome-$id-${outcome.name}',
      body:{'outcome':outcome==SampleFinancialOutcome.settled?'SIMULATED_SETTLED':'SIMULATED_REFUNDED'});
}
