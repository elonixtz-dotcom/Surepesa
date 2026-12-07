import 'package:flutter/foundation.dart';

enum Rail { mobileMoney, qr, card, bank, pushBill }
enum SaleStatus { pending, paid, declined }
enum SalePurpose { merchant, bill }

const maxDemoAmount = 99999999;
const demoNetworks = ['M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa'];
const demoBills = {'GePG demo bill': 50000, 'Demo school fees': 75000};
String tzs(int amount) {
  final raw = amount.toString();
  return 'TZS ${raw.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';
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
};

class Sale {
  const Sale({
    required this.id, required this.key, required this.amount, required this.rail,
    required this.purpose, required this.destination, required this.channel,
    required this.createdAt, this.status = SaleStatus.pending, this.completedAt,
  });
  final String id;
  final String key;
  final int amount;
  final Rail rail;
  final SalePurpose purpose;
  final String destination;
  final String channel;
  final DateTime createdAt;
  final SaleStatus status;
  final DateTime? completedAt;

  Sale settle(SaleStatus next, DateTime time) => Sale(
    id: id, key: key, amount: amount, rail: rail, purpose: purpose,
    destination: destination, channel: channel, createdAt: createdAt,
    status: next, completedAt: time,
  );

  // This is intentionally NOT TANQR or a real payment token.
  String get demoQr => 'SUREPESA-DEMO-NOT-PAYABLE:$id:$amount';
  String get receipt => [
    'SUREPESA POS — SIMULATION ONLY',
    'NOT PROOF OF PAYMENT',
    id, tzs(amount), destination, channel,
    'Status: ${statusName(status)}',
    createdAt.toLocal().toIso8601String(),
    if (completedAt != null) 'Resolved: ${completedAt!.toLocal().toIso8601String()}',
  ].join('\n');
}

/// Isolated demo store. No networking, no real accounts or payment credentials.
/// Production adapter must use server-generated intent IDs, idempotency and status.
class PosEngine extends ChangeNotifier {
  final Map<String, Sale> _sales = {};
  final Map<String, String> _keys = {};
  int _sequence = 0;
  bool _active = false;
  bool get active => _active;
  String? _demoPin;
  bool get hasDemoPin => _demoPin != null;
  bool haptics = true;
  DateTime? shiftStarted;

  List<Sale> get sales => List.unmodifiable(_sales.values.toList().reversed);
  int get pending => _sales.values.where((s) => s.status == SaleStatus.pending).length;
  int get merchantTotal => _sales.values.where((s) => s.status == SaleStatus.paid && s.purpose == SalePurpose.merchant).fold(0, (sum, s) => sum + s.amount);
  int get billTotal => _sales.values.where((s) => s.status == SaleStatus.paid && s.purpose == SalePurpose.bill).fold(0, (sum, s) => sum + s.amount);
  int get paidCount => _sales.values.where((s) => s.status == SaleStatus.paid).length;

  /// Local demonstration only. This PIN is not a production authentication mechanism.
  /// A real device must enroll and receive an authenticated, scoped server session.
  bool unlock(String pin) {
    if (!RegExp(r'^\d{6}
  void setHaptics(bool enabled) {
    haptics = enabled;
    notifyListeners();
  }
  Sale? find(String id) => _sales[id];

  Sale start({
    required String key, required int amount, required Rail rail,
    SalePurpose purpose = SalePurpose.merchant, String? bill,
    String? network, String? testPhone,
  }) {
    if (!active) throw StateError('Activate the demo terminal first.');
    if (key.isEmpty || amount <= 0 || amount > maxDemoAmount) {
      throw ArgumentError('Enter a valid whole-shilling amount.');
    }
    if (purpose == SalePurpose.bill && (bill == null || demoBills[bill] != amount)) {
      throw ArgumentError('Use a verified demo bill.');
    }
    if (rail == Rail.mobileMoney && !demoNetworks.contains(network)) {
      throw ArgumentError('Choose a demo mobile network.');
    }
    if ((rail == Rail.mobileMoney || rail == Rail.pushBill) &&
        !RegExp(r'^070000000[1-9]$').hasMatch(testPhone ?? '')) {
      throw ArgumentError('Use a demo number (0700000001–0700000009).');
    }
    final destination = purpose == SalePurpose.bill ? bill! : 'Demo Store · Till 01';
    final channel = rail == Rail.mobileMoney
        ? '$network · USSD push demo'
        : railName(rail);
    final previous = _keys[key];
    if (previous != null) {
      final existing = _sales[previous]!;
      if (existing.amount != amount || existing.rail != rail ||
          existing.purpose != purpose || existing.destination != destination ||
          existing.channel != channel) {
        throw StateError('Idempotency key already belongs to another payment.');
      }
      return existing;
    }
    final id = 'SP-DEMO-${(++_sequence).toString().padLeft(5, '0')}';
    final sale = Sale(id: id, key: key, amount: amount, rail: rail,
      purpose: purpose, destination: destination, channel: channel,
      createdAt: DateTime.now());
    _keys[key] = id;
    _sales[id] = sale;
    notifyListeners();
    return sale;
  }

  // Only the explicit sandbox operator controls can simulate provider outcomes.
  // A timeout/return to home never resolves a pending transaction.
  Sale resolve(String id, SaleStatus outcome) {
    if (!active) throw StateError('Terminal locked.');
    final sale = _sales[id];
    if (sale == null || outcome == SaleStatus.pending) throw ArgumentError('Invalid outcome.');
    if (sale.status != SaleStatus.pending) {
      if (sale.status != outcome) throw StateError('Payment already resolved.');
      return sale;
    }
    final updated = sale.settle(outcome, DateTime.now());
    _sales[id] = updated;
    notifyListeners();
    return updated;
  }
}
).hasMatch(pin)) return false;
    if (_demoPin != null && _demoPin != pin) return false;
    _demoPin ??= pin;
    _active = true;
    shiftStarted ??= DateTime.now();
    notifyListeners();
    return true;
  }
  void lock() {
    _active = false;
    notifyListeners();
  }
  void setHaptics(bool enabled) {
    haptics = enabled;
    notifyListeners();
  }
  Sale? find(String id) => _sales[id];

  Sale start({
    required String key, required int amount, required Rail rail,
    SalePurpose purpose = SalePurpose.merchant, String? bill,
    String? network, String? testPhone,
  }) {
    if (!active) throw StateError('Activate the demo terminal first.');
    if (key.isEmpty || amount <= 0 || amount > maxDemoAmount) {
      throw ArgumentError('Enter a valid whole-shilling amount.');
    }
    if (purpose == SalePurpose.bill && (bill == null || demoBills[bill] != amount)) {
      throw ArgumentError('Use a verified demo bill.');
    }
    if (rail == Rail.mobileMoney && !demoNetworks.contains(network)) {
      throw ArgumentError('Choose a demo mobile network.');
    }
    if ((rail == Rail.mobileMoney || rail == Rail.pushBill) &&
        !RegExp(r'^070000000[1-9]$').hasMatch(testPhone ?? '')) {
      throw ArgumentError('Use a demo number (0700000001–0700000009).');
    }
    final destination = purpose == SalePurpose.bill ? bill! : 'Demo Store · Till 01';
    final channel = rail == Rail.mobileMoney
        ? '$network · USSD push demo'
        : railName(rail);
    final previous = _keys[key];
    if (previous != null) {
      final existing = _sales[previous]!;
      if (existing.amount != amount || existing.rail != rail ||
          existing.purpose != purpose || existing.destination != destination ||
          existing.channel != channel) {
        throw StateError('Idempotency key already belongs to another payment.');
      }
      return existing;
    }
    final id = 'SP-DEMO-${(++_sequence).toString().padLeft(5, '0')}';
    final sale = Sale(id: id, key: key, amount: amount, rail: rail,
      purpose: purpose, destination: destination, channel: channel,
      createdAt: DateTime.now());
    _keys[key] = id;
    _sales[id] = sale;
    notifyListeners();
    return sale;
  }

  // Only the explicit sandbox operator controls can simulate provider outcomes.
  // A timeout/return to home never resolves a pending transaction.
  Sale resolve(String id, SaleStatus outcome) {
    if (!active) throw StateError('Terminal locked.');
    final sale = _sales[id];
    if (sale == null || outcome == SaleStatus.pending) throw ArgumentError('Invalid outcome.');
    if (sale.status != SaleStatus.pending) {
      if (sale.status != outcome) throw StateError('Payment already resolved.');
      return sale;
    }
    final updated = sale.settle(outcome, DateTime.now());
    _sales[id] = updated;
    notifyListeners();
    return updated;
  }
}
