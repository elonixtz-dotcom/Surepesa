import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa_pos/pos_engine.dart';

void main() {
  late PosEngine engine;
  setUp(() {
    engine = PosEngine()..unlock('246810');
  });
  tearDown(() => engine.dispose());

  test('money formatting and bounded input', () {
    expect(tzs(25000), 'TZS 25,000');
    expect(
      () => engine.start(key: 'x', amount: 0, rail: Rail.qr),
      throwsArgumentError,
    );
    expect(
      () => engine.start(key: 'x', amount: maxDemoAmount + 1, rail: Rail.qr),
      throwsArgumentError,
    );
  });
  test('all external mobile money options are demo only', () {
    for (final n in demoNetworks) {
      final s = engine.start(
        key: n,
        amount: 2500,
        rail: Rail.mobileMoney,
        network: n,
        testPhone: '0700000001',
      );
      expect(s.status, SaleStatus.pending);
      expect(s.channel, contains(n));
      expect(s.receipt, isNot(contains('0700000001')));
    }
    expect(
      () => engine.start(
        key: 'bad',
        amount: 10,
        rail: Rail.mobileMoney,
        network: 'M-Pesa',
        testPhone: '0755123456',
      ),
      throwsArgumentError,
    );
    expect(engine.merchantTotal, 0);
  });
  test('duplicate initiation returns original attempt', () {
    final a = engine.start(key: 'order1', amount: 25000, rail: Rail.qr);
    final b = engine.start(key: 'order1', amount: 25000, rail: Rail.qr);
    expect(a.id, b.id);
    expect(engine.sales.length, 1);
    expect(a.demoQr, startsWith('SUREPESA-DEMO-NOT-PAYABLE:'));
    expect(
      () => engine.start(key: 'order1', amount: 50000, rail: Rail.qr),
      throwsStateError,
    );
  });
  test('pending and decline never contribute to collected money', () {
    final a = engine.start(key: 'a', amount: 25000, rail: Rail.bank);
    final b = engine.start(key: 'b', amount: 1000, rail: Rail.card);
    engine.resolve(b.id, SaleStatus.declined);
    expect(engine.pending, 1);
    expect(engine.merchantTotal, 0);
    engine.resolve(a.id, SaleStatus.paid);
    engine.resolve(a.id, SaleStatus.paid);
    expect(engine.merchantTotal, 25000);
    expect(engine.pending, 0);
    expect(() => engine.resolve(a.id, SaleStatus.declined), throwsStateError);
    expect(engine.find(a.id)!.receipt, contains('NOT PROOF OF PAYMENT'));
  });
  test('bills use verified sample amount and separate totals', () {
    final a = engine.start(
      key: 'bill',
      amount: 50000,
      rail: Rail.qr,
      purpose: SalePurpose.bill,
      bill: 'GePG',
    );
    engine.resolve(a.id, SaleStatus.paid);
    expect(engine.billTotal, 50000);
    expect(engine.merchantTotal, 0);
    expect(
      () => engine.start(
        key: 'bad',
        amount: 5,
        rail: Rail.qr,
        purpose: SalePurpose.bill,
        bill: 'GePG',
      ),
      throwsArgumentError,
    );
  });
  test('demo PIN is required and wrong PIN does not unlock', () {
    final fresh = PosEngine();
    try {
      expect(fresh.unlock('12'), isFalse);
      expect(fresh.active, isFalse);
      expect(fresh.unlock('246810'), isTrue);
      fresh.lock();
      expect(fresh.unlock('000000'), isFalse);
      expect(fresh.active, isFalse);
      expect(fresh.unlock('246810'), isTrue);
    } finally {
      fresh.dispose();
    }
  });
  test(
    'locking prevents new or resolved payments, does not discard pending',
    () {
      final a = engine.start(key: 'a', amount: 2000, rail: Rail.qr);
      engine.lock();
      expect(
        () => engine.start(key: 'b', amount: 3000, rail: Rail.qr),
        throwsStateError,
      );
      expect(() => engine.resolve(a.id, SaleStatus.paid), throwsStateError);
      expect(engine.unlock('246810'), isTrue);
      expect(engine.find(a.id)!.status, SaleStatus.pending);
    },
  );
}
