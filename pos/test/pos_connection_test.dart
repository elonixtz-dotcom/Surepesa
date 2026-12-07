import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surepesa_pos/pos_api.dart';
import 'package:surepesa_pos/pos_design.dart';
import 'package:surepesa_pos/pos_engine.dart';

const terminal = {
  'id': 'device-1',
  'label': 'Till 02',
  'serial': 'SIM-002',
  'businessId': 'business-1',
  'businessName': 'Test merchant',
  'outletId': 'outlet-1',
  'outletName': 'Mikocheni',
  'cashierName': 'Test cashier',
  'status': 'ACTIVE',
};
Map<String, dynamic> session() => {
      'deviceToken': 'test-device-credential',
      'sessionToken': 'test-session-credential',
      'sessionExpiresAt':
          DateTime.now().add(const Duration(hours: 8)).toIso8601String(),
      'terminal': terminal,
      'sandbox': true,
    };
Map<String, dynamic> payment({
  String status = 'CREATED',
  String purpose = 'MERCHANT',
}) =>
    {
      'id': 'intent-1',
      'reference': 'SPI-TEST-001',
      'idempotencyKey': 'request-12345678',
      'amount': '2500.00',
      'status': status,
      'rail': 'QR',
      'purpose': purpose,
      'destination':
          purpose == 'BILL' ? 'GePG Government Bills' : 'Test merchant',
      'createdAt': '2026-12-07T08:00:00.000Z',
      'completedAt': status == 'SUCCEEDED' ? '2026-12-07T08:01:00.000Z' : null,
      'sandbox': true,
    };
http.Response jsonResponse(Object value, [int status = 200]) => http.Response(
      jsonEncode(value),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  ambientMotion =
      false; // endless background loops would never let tests settle
  test(
      'enrollment persists the device only and restart requires the server PIN session',
      () async {
    final store = MemoryEnrollmentStore();
    final requests = <http.Request>[];
    http.Client client() => MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/payments')) {
            return jsonResponse({'items': []});
          }
          return jsonResponse(session());
        });
    final engine = PosEngine(
      api: PosApi(client: client(), baseUrl: 'https://test.invalid'),
      store: store,
    );
    await engine.pair('ABCDEF123456', '246810');
    expect(engine.active, isTrue);
    expect(engine.terminalLabel, 'Till 02');
    expect(store.value!.keys, unorderedEquals(['deviceToken', 'terminal']));
    expect(jsonEncode(store.value), isNot(contains('246810')));
    expect(jsonEncode(store.value), isNot(contains('test-session-credential')));
    engine.dispose();
    final restored = PosEngine(
      api: PosApi(client: client(), baseUrl: 'https://test.invalid'),
      store: store,
    );
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.paired, isTrue);
    expect(restored.active, isFalse);
    await restored.unlockTerminal('246810');
    final unlock = requests.singleWhere(
      (request) => request.url.path.endsWith('/unlock'),
    );
    expect(unlock.headers['authorization'], 'Bearer test-device-credential');
    expect(restored.active, isTrue);
  });

  test(
    'double submit creates once and only server success counts as revenue',
    () async {
      Map<String, dynamic>? serverPayment;
      var creates = 0;
      final release = Completer<void>();
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/pair')) return jsonResponse(session());
        if (request.method == 'GET') {
          return jsonResponse({
            'items': serverPayment == null ? [] : [serverPayment],
            'summary': {
              'merchantTotal':
                  serverPayment?['status'] == 'SUCCEEDED' ? '2500.00' : '0.00',
              'billTotal': '0.00',
              'paidCount': serverPayment?['status'] == 'SUCCEEDED' ? 1 : 0,
              'pendingCount': serverPayment?['status'] == 'CREATED' ? 1 : 0,
              'declinedCount': 0,
              'day': '2026-12-07',
            },
          });
        }
        if (request.url.path.endsWith('/simulate')) {
          serverPayment = payment(status: 'SUCCEEDED');
          return jsonResponse(serverPayment!);
        }
        creates++;
        expect(request.headers['idempotency-key'], 'request-12345678');
        expect(
          request.headers['authorization'],
          'Bearer test-session-credential',
        );
        expect(jsonDecode(request.body)['amount'], '2500');
        await release.future;
        serverPayment = payment();
        return jsonResponse(serverPayment!, 201);
      });
      final engine = PosEngine(
        api: PosApi(client: client, baseUrl: 'https://test.invalid'),
      );
      addTearDown(engine.dispose);
      await engine.pair('ABCDEF123456', '246810');
      final first = engine.createSale(
        key: 'request-12345678',
        amount: 2500,
        rail: Rail.qr,
      );
      final second = engine.createSale(
        key: 'request-12345678',
        amount: 2500,
        rail: Rail.qr,
      );
      release.complete();
      expect((await first).id, (await second).id);
      expect(creates, 1);
      expect(engine.merchantTotal, 0);
      await engine.settleSale('intent-1', SaleStatus.paid);
      await engine.refresh();
      expect(engine.merchantTotal, 2500);
      expect(engine.find('intent-1')!.status, SaleStatus.paid);
      expect(
        () => engine.resolve('intent-1', SaleStatus.declined),
        throwsStateError,
      );
    },
  );

  test(
      'unknown network outcome stays pending and never falls back to local success',
      () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/pair')) return jsonResponse(session());
      if (request.method == 'GET') return jsonResponse({'items': []});
      if (request.url.path.endsWith('/simulate')) {
        throw http.ClientException('offline');
      }
      return jsonResponse(payment());
    });
    final engine = PosEngine(
      api: PosApi(client: client, baseUrl: 'https://test.invalid'),
    );
    addTearDown(engine.dispose);
    await engine.pair('ABCDEF123456', '246810');
    await engine.createSale(
      key: 'request-12345678',
      amount: 2500,
      rail: Rail.qr,
    );
    await expectLater(
      engine.settleSale('intent-1', SaleStatus.paid),
      throwsA(isA<PosApiException>()),
    );
    expect(engine.find('intent-1')!.status, SaleStatus.pending);
    expect(engine.merchantTotal, 0);
    expect(engine.paired, isTrue);
  });

  test(
    'server suspension locks a paired terminal instead of starting a preview',
    () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/pair')) return jsonResponse(session());
        if (request.method == 'GET') return jsonResponse({'items': []});
        return jsonResponse({
          'error': {
            'code': 'DEVICE_SUSPENDED',
            'message': 'Terminal suspended by merchant.',
          },
        }, 403);
      });
      final engine = PosEngine(
        api: PosApi(client: client, baseUrl: 'https://test.invalid'),
      );
      addTearDown(engine.dispose);
      await engine.pair('ABCDEF123456', '246810');
      await expectLater(
        engine.createSale(key: 'request-12345678', amount: 2500, rail: Rail.qr),
        throwsA(isA<PosApiException>()),
      );
      expect(engine.active, isFalse);
      expect(engine.paired, isTrue);
      expect(engine.sales, isEmpty);
      expect(
        () => engine.start(key: 'preview', amount: 2500, rail: Rail.qr),
        throwsStateError,
      );
    },
  );

  test(
      'revoked business approval keeps enrollment and pending payment with merchant guidance',
      () async {
    const guidance =
        'This business is not approved for POS payments. Check Business verification in Merchant.';
    final store = MemoryEnrollmentStore();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/pair')) return jsonResponse(session());
      if (request.method == 'GET') return jsonResponse({'items': []});
      if (request.url.path.endsWith('/simulate') ||
          request.url.path.endsWith('/unlock')) {
        return jsonResponse({
          'error': {
            'code': 'BUSINESS_VERIFICATION_REQUIRED',
            'message': guidance
          }
        }, 403);
      }
      return jsonResponse(payment());
    });
    final engine = PosEngine(
        api: PosApi(client: client, baseUrl: 'https://test.invalid'),
        store: store);
    addTearDown(engine.dispose);
    await engine.pair('ABCDEF123456', '246810');
    await engine.createSale(
        key: 'request-12345678', amount: 2500, rail: Rail.qr);
    final approvalRequired = isA<PosApiException>()
        .having((error) => error.code, 'code', 'BUSINESS_VERIFICATION_REQUIRED')
        .having((error) => error.status, 'status', 403)
        .having((error) => error.message, 'message', guidance);
    await expectLater(engine.settleSale('intent-1', SaleStatus.paid),
        throwsA(approvalRequired));
    expect(engine.connectionError, guidance);
    expect(engine.active, isFalse);
    expect(engine.paired, isTrue);
    expect(store.value!['deviceToken'], 'test-device-credential');
    expect(engine.find('intent-1')!.status, SaleStatus.pending);
    expect(engine.merchantTotal, 0);
    await expectLater(
        engine.unlockTerminal('246810'), throwsA(approvalRequired));
    expect(engine.active, isFalse);
    expect(() => engine.start(key: 'preview', amount: 2500, rail: Rail.qr),
        throwsStateError);
    expect(() => engine.resolve('intent-1', SaleStatus.paid), throwsStateError);
  });

  test('a key cannot be retried with a different payer or amount', () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/pair')) return jsonResponse(session());
      if (request.method == 'GET') return jsonResponse({'items': []});
      return jsonResponse(payment());
    });
    final engine = PosEngine(
      api: PosApi(client: client, baseUrl: 'https://test.invalid'),
    );
    addTearDown(engine.dispose);
    await engine.pair('ABCDEF123456', '246810');
    await engine.createSale(
      key: 'request-12345678',
      amount: 2500,
      rail: Rail.mobileMoney,
      network: 'M-Pesa',
      testPhone: '0700000001',
    );
    await expectLater(
      engine.createSale(
        key: 'request-12345678',
        amount: 2500,
        rail: Rail.mobileMoney,
        network: 'M-Pesa',
        testPhone: '0700000002',
      ),
      throwsStateError,
    );
  });

  test('unknown status and fractional amounts cannot become a paid sale', () {
    expect(
      () => Sale.fromJson({...payment(), 'status': 'UNKNOWN'}),
      throwsA(isA<PosApiException>()),
    );
    expect(
      () =>
          Sale.fromJson({...payment(status: 'SUCCEEDED'), 'amount': '2500.50'}),
      throwsA(isA<PosApiException>()),
    );
    expect(
      () => Sale.fromJson({...payment(status: 'SUCCEEDED'), 'sandbox': false}),
      throwsA(isA<PosApiException>()),
    );
  });
  test(
    'late old-device response cannot overwrite a newly paired terminal',
    () async {
      final oldResponse = Completer<http.Response>();
      var pairCount = 0, reads = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/pair')) {
          pairCount++;
          return jsonResponse({
            ...session(),
            'terminal': {...terminal, 'label': 'Till $pairCount'},
          });
        }
        if (request.url.path.endsWith('/lock')) return http.Response('', 204);
        reads++;
        if (reads == 2) return oldResponse.future;
        return jsonResponse({'items': []});
      });
      final engine = PosEngine(
        api: PosApi(client: client, baseUrl: 'https://test.invalid'),
      );
      addTearDown(engine.dispose);
      await engine.pair('ABCDEF123456', '246810');
      final oldRefresh = engine.refresh();
      await Future<void>.delayed(Duration.zero);
      await engine.forgetEnrollment();
      await engine.pair('NEWCODE12345', '246810');
      oldResponse.complete(
        jsonResponse({
          'items': [payment(status: 'SUCCEEDED')],
          'summary': {
            'merchantTotal': '2500.00',
            'billTotal': '0.00',
            'paidCount': 1,
            'pendingCount': 0,
            'declinedCount': 0,
            'day': '2026-12-07',
          },
        }),
      );
      await oldRefresh;
      expect(engine.terminalLabel, 'Till 2');
      expect(engine.active, isTrue);
      expect(engine.sales, isEmpty);
      expect(engine.merchantTotal, 0);
      expect(engine.connectionError, isNull);
    },
  );
  test(
      'a polling snapshot started before a mutation cannot regress daily totals',
      () async {
    final staleResponse = Completer<http.Response>();
    var reads = 0;
    Map<String, dynamic> page({bool stale = false}) => {
          'items': [payment(status: stale ? 'CREATED' : 'SUCCEEDED')],
          'summary': {
            'merchantTotal': stale ? '0.00' : '2500.00',
            'billTotal': '0.00',
            'paidCount': stale ? 0 : 1,
            'pendingCount': stale ? 1 : 0,
            'declinedCount': 0,
            'day': '2026-12-07'
          },
        };
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/pair')) return jsonResponse(session());
      if (request.url.path.endsWith('/simulate'))
        return jsonResponse(payment(status: 'SUCCEEDED'));
      reads++;
      if (reads == 2) return staleResponse.future;
      return jsonResponse(page());
    });
    final engine =
        PosEngine(api: PosApi(client: client, baseUrl: 'https://test.invalid'));
    addTearDown(engine.dispose);
    await engine.pair('ABCDEF123456', '246810');
    expect(engine.merchantTotal, 2500);
    final observedTotals = <int>[];
    engine.addListener(() => observedTotals.add(engine.merchantTotal));
    final oldPoll = engine.refresh();
    await Future<void>.delayed(Duration.zero);
    final retry = engine.settleSale('intent-1', SaleStatus.paid);
    await Future<void>.delayed(Duration.zero);
    staleResponse.complete(jsonResponse(page(stale: true)));
    await oldPoll;
    await retry;
    expect(reads, greaterThanOrEqualTo(3));
    expect(observedTotals, isNot(contains(0)));
    expect(engine.merchantTotal, 2500);
    expect(engine.find('intent-1')!.status, SaleStatus.paid);
  });
}
