import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'pos_api.dart';

enum Rail { mobileMoney, qr, card, bank, pushBill }

enum SaleStatus { pending, paid, declined, expired, cancelled }

enum SalePurpose { merchant, bill }

const maxDemoAmount = 99999999;
const demoNetworks = ['M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa'];
const cardNetworks = ['Visa', 'Mastercard', 'UnionPay'];
const bankNetworks = ['CRDB Bank', 'Other bank'];
// Retained only for the isolated engine fixture; the bill menu never uses these.
const demoBills = {'GePG': 50000, 'School fees': 75000};
String tzs(int amount) =>
    'TZS ${amount.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';
int wholeTzs(dynamic value) {
  final text = value.toString();
  if (!RegExp(r'^\d+(\.0{1,2})?$').hasMatch(text)) {
    throw const PosApiException('The server returned an unsupported amount.');
  }
  return int.parse(text.split('.').first);
}

String railName(Rail rail) => switch (rail) {
      Rail.mobileMoney => 'Mobile money',
      Rail.qr => 'Scan to pay',
      Rail.card => 'Card',
      Rail.bank => 'Bank payment',
      Rail.pushBill => 'Live PushBill',
    };
String statusName(SaleStatus status) => switch (status) {
      SaleStatus.pending => 'Pending',
      SaleStatus.paid => 'Simulated paid',
      SaleStatus.declined => 'Declined',
      SaleStatus.expired => 'Expired',
      SaleStatus.cancelled => 'Cancelled',
    };
String railCode(Rail rail) => switch (rail) {
      Rail.mobileMoney => 'MOBILE_MONEY',
      Rail.qr => 'QR',
      Rail.card => 'CARD',
      Rail.bank => 'BANK',
      Rail.pushBill => 'PUSH_BILL',
    };

class PosBiller {
  const PosBiller({
    required this.code,
    required this.name,
    required this.category,
    required this.referenceLabel,
  });
  factory PosBiller.fromJson(Map<String, dynamic> data) => PosBiller(
        code: data['code'] as String,
        name: data['name'] as String,
        category: data['category'] as String,
        referenceLabel: data['referenceLabel'] as String,
      );
  final String code, name, category, referenceLabel;
}

class PosBillInquiry {
  const PosBillInquiry({
    required this.id,
    required this.biller,
    required this.reference,
    required this.beneficiary,
    required this.description,
    required this.status,
    required this.variable,
    this.amount,
    this.minimum,
    this.maximum,
    this.failureReason,
  });
  factory PosBillInquiry.fromJson(Map<String, dynamic> data) => PosBillInquiry(
        id: data['id'] as String,
        biller: PosBiller.fromJson(data['biller'] as Map<String, dynamic>),
        reference: data['reference'] as String,
        beneficiary: data['beneficiaryName'] as String? ?? '',
        description: data['description'] as String? ?? '',
        status: data['status'] as String,
        variable: data['amountType'] == 'VARIABLE',
        amount: data['amount'] == null ? null : wholeTzs(data['amount']),
        minimum: data['minAmount'] == null ? null : wholeTzs(data['minAmount']),
        maximum: data['maxAmount'] == null ? null : wholeTzs(data['maxAmount']),
        failureReason: data['failureReason'] as String?,
      );
  final String id, reference, beneficiary, description, status;
  final PosBiller biller;
  final bool variable;
  final int? amount, minimum, maximum;
  final String? failureReason;
}

class BillSelection {
  const BillSelection(this.inquiry, this.amount);
  final PosBillInquiry inquiry;
  final int amount;
}

class Sale {
  const Sale({
    required this.id,
    required this.key,
    required this.amount,
    required this.rail,
    required this.purpose,
    required this.destination,
    required this.channel,
    required this.createdAt,
    this.status = SaleStatus.pending,
    this.completedAt,
    this.reference,
    this.transactionReference,
    this.billReference,
    this.shared = false,
  });
  final String id, key, destination, channel;
  final String? reference, transactionReference, billReference;
  final int amount;
  final Rail rail;
  final SalePurpose purpose;
  final DateTime createdAt;
  final SaleStatus status;
  final DateTime? completedAt;
  final bool shared;

  factory Sale.fromJson(Map<String, dynamic> data, {String? key}) {
    if (data['sandbox'] != true) {
      throw const PosApiException('This terminal accepts test payments only.');
    }
    final rail = Rail.values
        .where((value) => railCode(value) == data['rail'])
        .firstOrNull;
    if (rail == null) {
      throw const PosApiException(
        'Unrecognized payment method from the server.',
      );
    }
    final status = switch (data['status']) {
      'CREATED' || 'PENDING' => SaleStatus.pending,
      'SUCCEEDED' => SaleStatus.paid,
      'FAILED' => SaleStatus.declined,
      'EXPIRED' => SaleStatus.expired,
      'CANCELLED' => SaleStatus.cancelled,
      _ => throw const PosApiException(
          'Unrecognized payment status. Refresh activity before continuing.',
        ),
    };
    final provider = data['provider'] as String?;
    return Sale(
      id: data['id'] as String,
      key: key ?? data['idempotencyKey'] as String? ?? data['id'] as String,
      reference: data['reference'] as String?,
      transactionReference: data['transactionReference'] as String?,
      billReference: data['billReference'] as String?,
      shared: true,
      amount: wholeTzs(data['amount']),
      rail: rail,
      purpose:
          data['purpose'] == 'BILL' ? SalePurpose.bill : SalePurpose.merchant,
      destination: data['destination'] as String,
      channel: _channel(rail, provider),
      createdAt: DateTime.parse(data['createdAt'] as String),
      status: status,
      completedAt: data['completedAt'] == null
          ? null
          : DateTime.parse(data['completedAt'] as String),
    );
  }
  static String _channel(Rail rail, String? provider) =>
      rail == Rail.mobileMoney
          ? '$provider · USSD push'
          : provider != null && (rail == Rail.card || rail == Rail.bank)
              ? '$provider · ${railName(rail)}'
              : railName(rail);
  Sale settle(SaleStatus next, DateTime time) => Sale(
        id: id,
        key: key,
        amount: amount,
        rail: rail,
        purpose: purpose,
        destination: destination,
        channel: channel,
        createdAt: createdAt,
        status: next,
        completedAt: time,
        reference: reference,
        transactionReference: transactionReference,
        billReference: billReference,
        shared: shared,
      );
  String get displayReference => reference ?? id;
  String get demoQr => 'SUREPESA-DEMO-NOT-PAYABLE:$id:$amount';
  String get receipt => [
        'SUREPESA POS — SIMULATION ONLY',
        'NOT PROOF OF PAYMENT',
        displayReference,
        tzs(amount),
        destination,
        channel,
        if (billReference != null) 'Bill: $billReference',
        'Status: ${statusName(status)}',
        if (shared) 'Recorded by the shared merchant API',
        if (transactionReference != null) 'Ledger: $transactionReference',
        createdAt.toLocal().toIso8601String(),
        if (completedAt != null)
          'Resolved: ${completedAt!.toLocal().toIso8601String()}',
      ].join('\n');
}

/// A preview engine when unpaired; after enrollment every payment and outcome is
/// authoritative on the shared API. Network failure never falls back to preview.
class PosEngine extends ChangeNotifier {
  PosEngine({
    PosApi? api,
    EnrollmentStore? store,
    this.pollInterval = const Duration(seconds: 4),
  })  : _api = api,
        _store = store ?? MemoryEnrollmentStore() {
    initialized = api == null;
  }
  final PosApi? _api;
  final EnrollmentStore _store;
  final Duration pollInterval;
  final Map<String, Sale> _sales = {};
  final Map<String, String> _keys = {};
  final Map<String, Future<Sale>> _creating = {};
  final Map<String, String> _requestBodies = {};
  final Map<String, Future<Sale>> _settling = {};
  int _sequence = 0, _epoch = 0, _revision = 0;
  bool _refreshAgain = false;
  Future<void> _storageTask = Future.value();
  bool _active = false, _disposed = false;
  String? _demoPin, _deviceToken, _sessionToken;
  DateTime? _sessionExpiresAt;
  Map<String, dynamic>? _terminal;
  Map<String, dynamic>? _summary;
  Timer? _poll;
  Future<void>? _refreshing;
  bool initialized = false, syncing = false;
  String? connectionError;
  DateTime? lastSynced;
  bool haptics = true;
  DateTime? shiftStarted;
  List<PosBiller> billers = const [];
  bool get active => _active;
  bool get paired => _deviceToken != null;
  bool get canConnect => _api != null;
  bool get hasDemoPin => paired || _demoPin != null;
  String get terminalLabel =>
      _terminal?['label'] as String? ?? 'Preview terminal';
  String get businessName =>
      _terminal?['businessName'] as String? ?? 'Offline preview';
  String get outletName =>
      _terminal?['outletName'] as String? ?? 'Mikocheni · Till 01';
  String get cashierName => _terminal?['cashierName'] as String? ?? '';
  List<Sale> get sales => List.unmodifiable(
        _sales.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  int get pending => paired && _summary != null
      ? _summary!['pendingCount'] as int
      : _sales.values.where((s) => s.status == SaleStatus.pending).length;
  int get merchantTotal => paired && _summary != null
      ? wholeTzs(_summary!['merchantTotal'])
      : _sales.values
          .where(
            (s) =>
                s.status == SaleStatus.paid &&
                s.purpose == SalePurpose.merchant,
          )
          .fold(0, (sum, s) => sum + s.amount);
  int get billTotal => paired && _summary != null
      ? wholeTzs(_summary!['billTotal'])
      : _sales.values
          .where(
            (s) => s.status == SaleStatus.paid && s.purpose == SalePurpose.bill,
          )
          .fold(0, (sum, s) => sum + s.amount);
  int get paidCount => paired && _summary != null
      ? _summary!['paidCount'] as int
      : _sales.values.where((s) => s.status == SaleStatus.paid).length;
  int get declinedCount => paired && _summary != null
      ? _summary!['declinedCount'] as int
      : _sales.values.where((s) => s.status == SaleStatus.declined).length;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _current(int epoch) => !_disposed && epoch == _epoch;
  void _checkEpoch(int epoch) {
    if (!_current(epoch)) {
      throw const PosApiException(
        'The terminal session changed. Return and unlock to continue.',
        code: 'SESSION_CHANGED',
      );
    }
  }

  void _resetAsyncContext() {
    _epoch++;
    _poll?.cancel();
    _refreshing = null;
    _refreshAgain = false;
    _creating.clear();
    _settling.clear();
  }

  void _clearHistory() {
    _sales.clear();
    _keys.clear();
    _requestBodies.clear();
    _summary = null;
    lastSynced = null;
    syncing = false;
    shiftStarted = null;
  }

  Future<void> _persist(Future<void> Function() action) {
    final next = _storageTask.then((_) => action());
    _storageTask = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<void> initialize() async {
    final epoch = _epoch;
    try {
      final enrollment = await _store.read();
      if (!_current(epoch)) return;
      if (enrollment != null &&
          enrollment['deviceToken'] is String &&
          enrollment['terminal'] is Map<String, dynamic>) {
        _deviceToken = enrollment['deviceToken'] as String;
        _terminal = enrollment['terminal'] as Map<String, dynamic>;
      }
    } catch (_) {
      if (_current(epoch)) {
        connectionError = 'This browser could not restore terminal enrollment.';
      }
    } finally {
      if (_current(epoch)) {
        initialized = true;
        _notify();
      }
    }
  }

  Future<void> pair(String code, String pin) async {
    if (_api == null) {
      throw const PosApiException(
        'Merchant connection is unavailable in this preview.',
      );
    }
    final epoch = _epoch;
    final data = await _api.request(
      'POST',
      '/pair',
      body: {'code': code.trim(), 'pin': pin},
    );
    if (data['sandbox'] != true) {
      throw const PosApiException('This terminal accepts test payments only.');
    }
    _checkEpoch(epoch);
    final token = data['deviceToken'] as String;
    final terminal = data['terminal'] as Map<String, dynamic>;
    await _persist(() async {
      _checkEpoch(epoch);
      await _store.write({'deviceToken': token, 'terminal': terminal});
    });
    _checkEpoch(epoch);
    _deviceToken = token;
    _clearHistory();
    _acceptSession(data);
    await refresh();
  }

  Future<bool> unlockTerminal(String pin) async {
    if (!paired) return unlock(pin);
    if (_api == null) {
      throw const PosApiException('The merchant service is unavailable.');
    }
    final epoch = _epoch;
    try {
      final data = await _api.request(
        'POST',
        '/unlock',
        token: _deviceToken,
        body: {'pin': pin},
      );
      _checkEpoch(epoch);
      _acceptSession(data);
      await refresh();
      return true;
    } on PosApiException catch (error) {
      if (_current(epoch)) {
        connectionError = error.message;
        _notify();
      }
      rethrow;
    }
  }

  void _acceptSession(Map<String, dynamic> data) {
    if (data['sandbox'] != true) {
      throw const PosApiException('This terminal accepts test payments only.');
    }
    _resetAsyncContext();
    _sessionToken = data['sessionToken'] as String;
    _sessionExpiresAt = DateTime.parse(data['sessionExpiresAt'] as String);
    _terminal = data['terminal'] as Map<String, dynamic>;
    _active = true;
    initialized = true;
    connectionError = null;
    shiftStarted ??= DateTime.now();
    _poll?.cancel();
    _poll = Timer.periodic(pollInterval, (_) {
      if (_active) unawaited(refresh());
    });
    _notify();
  }

  bool unlock(String pin) {
    if (paired) {
      throw StateError('Use the merchant PIN session to unlock this terminal.');
    }
    if (!RegExp(r'^\d{6}$').hasMatch(pin) ||
        (_demoPin != null && _demoPin != pin)) {
      return false;
    }
    _demoPin ??= pin;
    _active = true;
    shiftStarted ??= DateTime.now();
    _notify();
    return true;
  }

  void lock() {
    final session = _sessionToken;
    _resetAsyncContext();
    _active = false;
    _sessionToken = null;
    _sessionExpiresAt = null;
    syncing = false;
    if (session != null && _api != null) {
      unawaited(
        _api
            .request('POST', '/lock', token: session)
            .then<void>((_) {}, onError: (_) {}),
      );
    }
    _notify();
  }

  Future<void> forgetEnrollment() async {
    lock();
    _deviceToken = null;
    _terminal = null;
    _clearHistory();
    _demoPin = null;
    await _persist(_store.clear);
    connectionError = null;
    _notify();
  }

  void setHaptics(bool enabled) {
    haptics = enabled;
    _notify();
  }

  Sale? find(String id) => _sales[id];
  String newRequestKey() {
    final random = Random.secure();
    return 'pos-${DateTime.now().microsecondsSinceEpoch}-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? key,
  }) async {
    if (!_active ||
        _sessionToken == null ||
        _api == null ||
        _sessionExpiresAt == null ||
        !_sessionExpiresAt!.isAfter(DateTime.now())) {
      if (paired) lock();
      throw const PosApiException('Unlock your terminal to continue.');
    }
    final epoch = _epoch;
    try {
      final data = await _api.request(
        method,
        path,
        token: _sessionToken,
        body: body,
        idempotencyKey: key,
      );
      _checkEpoch(epoch);
      return data;
    } on PosApiException catch (error) {
      if (!_current(epoch)) rethrow;
      connectionError = error.message;
      if (error.status == 401 || error.status == 403) {
        _resetAsyncContext();
        _active = false;
        _sessionToken = null;
        syncing = false;
      }
      _notify();
      rethrow;
    }
  }

  Future<void> refresh() {
    if (!paired || !active) return Future.value();
    final epoch = _epoch;
    return _refreshing ??= _refresh(epoch).whenComplete(() {
      if (_current(epoch)) {
        _refreshing = null;
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh());
        }
      }
    });
  }

  Future<void> _refresh(int epoch) async {
    final revision = _revision;
    syncing = true;
    _notify();
    try {
      final data = await _request('GET', '/payments');
      _checkEpoch(epoch);
      if (revision != _revision) {
        _refreshAgain = true;
        return;
      }
      final summary = data['summary'] as Map<String, dynamic>?;
      if (summary != null) {
        wholeTzs(summary['merchantTotal']);
        wholeTzs(summary['billTotal']);
        for (final field in ['paidCount', 'pendingCount', 'declinedCount']) {
          if (summary[field] is! int || (summary[field] as int) < 0) {
            throw const PosApiException(
                'The service returned an invalid daily summary.');
          }
        }
      }
      final items = (data['items'] as List)
          .map((row) => Sale.fromJson(row as Map<String, dynamic>))
          .toList();
      for (final sale in items) {
        // A delayed polling response cannot undo a confirmed final outcome.
        if (_sales[sale.id]?.status != null &&
            _sales[sale.id]!.status != SaleStatus.pending &&
            sale.status == SaleStatus.pending) {
          continue;
        }
        _sales[sale.id] = sale;
      }
      _summary = summary;
      connectionError = null;
      lastSynced = DateTime.now();
    } on PosApiException catch (error) {
      if (_current(epoch)) connectionError = error.message;
    } catch (_) {
      if (_current(epoch)) {
        connectionError =
            'Could not refresh activity. Existing statuses are unchanged.';
      }
    } finally {
      if (_current(epoch)) {
        syncing = false;
        _notify();
      }
    }
  }

  Future<void> _refreshAfterMutation(int epoch) async {
    final previous = _refreshing;
    if (previous != null) await previous;
    if (_current(epoch) && active) await refresh();
  }

  Future<List<PosBiller>> loadBillers() async {
    if (!paired) {
      return [
        const PosBiller(
          code: 'GEPG',
          name: 'GePG Government Bills',
          category: 'GOVERNMENT',
          referenceLabel: 'Control number',
        ),
        const PosBiller(
          code: 'LUKU',
          name: 'TANESCO LUKU',
          category: 'ELECTRICITY',
          referenceLabel: 'Meter number',
        ),
        const PosBiller(
          code: 'DAWASA',
          name: 'DAWASA Water',
          category: 'WATER',
          referenceLabel: 'Account number',
        ),
      ];
    }
    final data = await _request('GET', '/billers');
    billers = (data['items'] as List)
        .map((row) => PosBiller.fromJson(row as Map<String, dynamic>))
        .toList();
    return billers;
  }

  Future<PosBillInquiry> inquireBill(
    String reference, {
    String? billerCode,
  }) async {
    if (!paired) {
      throw const PosApiException(
        'Connect this terminal from Merchant → Enterprise → POS devices to look up a bill.',
      );
    }
    final data = await _request(
      'POST',
      '/bill-inquiries',
      body: {
        'reference': reference.trim(),
        if (billerCode != null) 'billerCode': billerCode,
      },
    );
    return PosBillInquiry.fromJson(data);
  }

  Future<Sale> createSale({
    required String key,
    required int amount,
    required Rail rail,
    BillSelection? bill,
    String? network,
    String? testPhone,
  }) {
    if (!paired) {
      return Future.sync(
        () => start(
          key: key,
          amount: amount,
          rail: rail,
          purpose: bill == null ? SalePurpose.merchant : SalePurpose.bill,
          bill: bill?.inquiry.biller.name,
          network: network,
          testPhone: testPhone,
        ),
      );
    }
    final body = <String, dynamic>{
      'amount': amount.toString(),
      'rail': railCode(rail),
      if (network != null) 'provider': network,
      if (testPhone != null) 'payerPhone': testPhone,
      if (bill != null) 'billInquiryId': bill.inquiry.id,
    };
    final fingerprint = jsonEncode(body);
    if (_requestBodies[key] != null && _requestBodies[key] != fingerprint) {
      return Future.error(
        StateError(
          'This attempt already belongs to another payment. Return to Collect to start a new one.',
        ),
      );
    }
    _requestBodies[key] = fingerprint;
    if (_keys[key] != null) return Future.value(_sales[_keys[key]]!);
    final epoch = _epoch;
    return _creating[key] ??=
        _request('POST', '/payments', body: body, key: key).then((data) async {
      _checkEpoch(epoch);
      final sale = Sale.fromJson(data, key: key);
      _sales[sale.id] = sale;
      _keys[key] = sale.id;
      connectionError = null;
      _revision++;
      _notify();
      await _refreshAfterMutation(epoch);
      _checkEpoch(epoch);
      return sale;
    }).whenComplete(() {
      if (_current(epoch)) _creating.remove(key);
    });
  }

  Future<Sale> settleSale(String id, SaleStatus outcome) {
    if (!paired) return Future.sync(() => resolve(id, outcome));
    if (outcome != SaleStatus.paid && outcome != SaleStatus.declined) {
      return Future.error(ArgumentError('Invalid outcome.'));
    }
    final epoch = _epoch;
    return _settling[id] ??= _request(
      'POST',
      '/payments/$id/simulate',
      body: {
        'outcome': outcome == SaleStatus.paid ? 'APPROVE' : 'DECLINE',
      },
    ).then((data) async {
      _checkEpoch(epoch);
      final sale = Sale.fromJson(data);
      _sales[sale.id] = sale;
      connectionError = null;
      _revision++;
      _notify();
      await _refreshAfterMutation(epoch);
      _checkEpoch(epoch);
      return sale;
    }).whenComplete(() {
      if (_current(epoch)) _settling.remove(id);
    });
  }

  Sale start({
    required String key,
    required int amount,
    required Rail rail,
    SalePurpose purpose = SalePurpose.merchant,
    String? bill,
    String? network,
    String? testPhone,
  }) {
    if (paired) throw StateError('Connected payments must use the shared API.');
    if (!active) throw StateError('Activate the preview terminal first.');
    if (key.isEmpty || amount <= 0 || amount > maxDemoAmount) {
      throw ArgumentError('Enter a valid whole-shilling amount.');
    }
    if (purpose == SalePurpose.bill &&
        (bill == null || demoBills[bill] != amount)) {
      throw ArgumentError('Use a verified demo bill.');
    }
    if (rail == Rail.mobileMoney && !demoNetworks.contains(network)) {
      throw ArgumentError('Choose a demo mobile network.');
    }
    if ((rail == Rail.mobileMoney || rail == Rail.pushBill) &&
        !RegExp(r'^070000000[1-9]$').hasMatch(testPhone ?? '')) {
      throw ArgumentError('Use a demo number (0700000001–0700000009).');
    }
    if (rail == Rail.card && network != null && !cardNetworks.contains(network)) {
      throw ArgumentError('Unknown card network.');
    }
    if (rail == Rail.bank && network != null && !bankNetworks.contains(network)) {
      throw ArgumentError('Unknown bank.');
    }
    final destination =
        purpose == SalePurpose.bill ? bill! : 'Mikocheni · Till 01';
    final channel = Sale._channel(rail, network);
    final fingerprint = jsonEncode([
      amount,
      rail.name,
      purpose.name,
      destination,
      channel,
      testPhone,
    ]);
    if (_requestBodies[key] != null && _requestBodies[key] != fingerprint) {
      throw StateError('Idempotency key already belongs to another payment.');
    }
    _requestBodies[key] = fingerprint;
    final previous = _keys[key];
    if (previous != null) return _sales[previous]!;
    final id = 'SP-DEMO-${(++_sequence).toString().padLeft(5, '0')}';
    final sale = Sale(
      id: id,
      key: key,
      amount: amount,
      rail: rail,
      purpose: purpose,
      destination: destination,
      channel: channel,
      createdAt: DateTime.now(),
    );
    _keys[key] = id;
    _sales[id] = sale;
    _notify();
    return sale;
  }

  Sale resolve(String id, SaleStatus outcome) {
    if (paired) {
      throw StateError(
        'Connected outcomes must be confirmed by the shared API.',
      );
    }
    if (!active) throw StateError('Terminal locked.');
    final sale = _sales[id];
    if (sale == null ||
        (outcome != SaleStatus.paid && outcome != SaleStatus.declined)) {
      throw ArgumentError('Invalid outcome.');
    }
    if (sale.status != SaleStatus.pending) {
      if (sale.status != outcome) throw StateError('Payment already resolved.');
      return sale;
    }
    final updated = sale.settle(outcome, DateTime.now());
    _sales[id] = updated;
    _notify();
    return updated;
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _poll?.cancel();
    _api?.close();
    super.dispose();
  }
}
