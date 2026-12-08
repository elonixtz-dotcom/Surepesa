import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'demo_fixtures.dart';

/// Demo mode (--dart-define=DEMO=true): an in-app stand-in for Neon Auth and the SurePesa
/// API that answers with responses recorded from the real API on a TEST database
/// (backend/scripts/record-demo-fixtures.ts). Synthetic data only; no network calls.
///
/// Used for design review, screenshots and offline demos. Any email and password signs in,
/// and the PIN is accepted as typed.
class DemoBackend {
  DemoBackend._(this._recorded);

  factory DemoBackend() {
    final list = (jsonDecode(demoFixturesJson) as List<dynamic>).cast<Map<String, dynamic>>();
    return DemoBackend._(list);
  }

  final List<Map<String, dynamic>> _recorded;

  static final _id = RegExp(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|SPX-[A-Z0-9]+|SPB-[A-Z0-9]+',
  );

  /// The path with ids replaced, so any card, circle or receipt id finds a recorded answer.
  static String _shape(String path) => path.replaceAll(_id, ':id');

  /// A token that never needs refreshing during a demo.
  static final String demoJwt = () {
    String part(Map<String, Object> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
    final exp = DateTime.now().add(const Duration(days: 365)).millisecondsSinceEpoch ~/ 1000;
    return '${part({'alg': 'none'})}.${part({'sub': 'demo', 'exp': exp})}.demo';
  }();

  late final http.Client client = MockClient((request) async {
    await Future<void>.delayed(const Duration(milliseconds: 250)); // feels like a network
    final path = request.url.path;

    if (path.contains('/auth/')) {
      if (path.endsWith('/token')) return _json({'token': demoJwt});
      return http.Response('{}', 200, headers: {
        'content-type': 'application/json',
        'set-auth-jwt': demoJwt,
        'set-cookie': '__Secure-neon-auth.session_token=demo; Path=/; HttpOnly',
      });
    }

    if (path == '/v1/payments/recipient') return _json(_demoRecipient(request.body));
    final rotation = _demoRotations(request.method, path);
    if (rotation != null) return rotation;

    final full = request.url.hasQuery ? '$path?${request.url.query}' : path;
    final hit = _find(request.method, full) ?? _find(request.method, path);
    if (hit != null && request.method == 'GET' && RegExp(r'^/v1/circles/[0-9a-f-]{36}$').hasMatch(path)) {
      return _json(_withFamily(hit['body'] as Map<String, dynamic>), status: hit['status'] as int);
    }
    if (hit != null) {
      final status = hit['status'] as int;
      return status == 204 ? http.Response('', 204) : _json(hit['body'], status: status);
    }

    // Writes without a recording succeed quietly, so every button can be tried.
    if (request.method != 'GET') return _json(<String, dynamic>{}, status: 200);
    return _json({
      'error': {'code': 'NOT_IN_DEMO', 'message': 'This screen has no demo data yet.'},
    }, status: 404);
  });

  static const _rotationId = '00000000-0000-4000-8000-0000000003a1';

  /// A synthetic rotating-savings pot in the demo Circle: round 2 of 5, two paid, one late.
  http.Response? _demoRotations(String method, String path) {
    if (method == 'POST' && RegExp(r'^/v1/circles/[0-9a-f-]{36}/rotations$').hasMatch(path)) {
      return _json({'id': _rotationId, 'status': 'PENDING_ACCEPTANCE'}, status: 201);
    }
    if (method == 'POST' && path.startsWith('/v1/circles/rotations/')) {
      return _json(
          {'transactionId': _rotationId, 'reference': 'SPX-DEMO7ROUND', 'status': 'SUCCESS', 'amountMinor': '5000000', 'payout': null},
          status: 201);
    }
    final list = RegExp(r'^/v1/circles/([0-9a-f-]{36})/rotations$').firstMatch(path);
    final one = path == '/v1/circles/rotations/$_rotationId';
    if (method != 'GET' || (list == null && !one)) return null;

    final circle = _recorded.lastWhere((r) => r['method'] == 'GET' && RegExp(r'^/v1/circles/[0-9a-f-]{36}$').hasMatch(r['path'] as String),
        orElse: () => const {});
    if (circle.isEmpty) return null;
    final c = _withFamily(circle['body'] as Map<String, dynamic>);
    final members = (c['members'] as List<dynamic>).cast<Map<String, dynamic>>();
    final me = members.first['userId'] as String;
    // Order: Baba first (already received), then you, then the rest.
    final order = [members[1], members[0], ...members.skip(2)];
    const each = 5000000; // TZS 50,000.00
    final pot = each * order.length;
    String day(int month) => '2026-${month.toString().padLeft(2, '0')}-15';
    Map<String, dynamic> person(Map<String, dynamic> m) => {'userId': m['userId'], 'name': m['name'], 'phone': m['phone']};
    Map<String, dynamic> paid(Map<String, dynamic> m, String at, String ref) =>
        {'userId': m['userId'], 'name': m['name'], 'amountMinor': '$each', 'paidAt': at, 'reference': ref, 'method': 'SUREPESA_WALLET'};
    final rounds = [
      for (final (i, m) in order.indexed)
        {
          'number': i + 1,
          'status': i == 0 ? 'PAID_OUT' : (i == 1 ? 'COLLECTING' : 'UPCOMING'),
          'dueDate': i == 0 ? day(11) : (i == 1 ? day(12) : '2027-${(i - 1).toString().padLeft(2, '0')}-15'),
          'recipient': person(m),
          'collectedMinor': i == 0 ? '$pot' : (i == 1 ? '${each * 2}' : '0'),
          'payoutReference': i == 0 ? 'SPX-DEMOPAYOUT1' : null,
          'paidOutAt': i == 0 ? '2026-11-14T16:20:00.000Z' : null,
          'payments': i == 0
              ? [for (final (k, x) in order.indexed) paid(x, '2026-11-1${k}T09:0$k:00.000Z', 'SPX-DEMOR1P$k')]
              : i == 1
                  ? [paid(order[2], '2026-12-02T08:15:00.000Z', 'SPX-DEMOR2P2'), paid(order[3], '2026-12-04T19:40:00.000Z', 'SPX-DEMOR2P3')]
                  : <Map<String, dynamic>>[],
          'outstanding': i == 1
              ? [
                  for (final (k, x) in order.indexed)
                    if (k != 2 && k != 3) {'userId': x['userId'], 'name': x['name'], 'late': k == 0}
                ]
              : <Map<String, dynamic>>[],
        },
    ];
    final summary = {
      'id': _rotationId,
      'payNumber': '48203175',
      'status': 'ACTIVE',
      'contributionMinor': '$each',
      'potMinor': '$pot',
      'currencyCode': 'TZS',
      'frequency': 'MONTHLY',
      'members': order.length,
      'currentRound': 2,
      'heldMinor': '${each * 2}',
    };
    if (list != null) {
      return _json({
        'items': [summary],
      });
    }
    return _json({
      ...summary,
      'circle': {'id': c['id'], 'name': c['name'], 'reference': c['reference']},
      'startDate': day(11),
      'createdById': me,
      'me': {'userId': me, 'position': 2, 'accepted': true, 'paidCurrentRound': false},
      'order': [
        for (final (i, m) in order.indexed) {'position': i + 1, ...person(m), 'accepted': true}
      ],
      'rounds': rounds,
    });
  }

  /// The demo Circle with a few synthetic relatives, so screens that list members have people to show.
  static Map<String, dynamic> _withFamily(Map<String, dynamic> circle) {
    final members = List<dynamic>.of(circle['members'] as List<dynamic>? ?? const []);
    const family = [
      ('Baba Mushi', '+255712345610'),
      ('Mama Mushi', '+255754000221'),
      ('Kaka Juma', '+255683220114'),
      ('Dada Neema', '+255621880402'),
    ];
    for (final (i, (name, phone)) in family.indexed) {
      members.add({
        'memberId': '00000000-0000-4000-8000-00000000010$i',
        'userId': '00000000-0000-4000-8000-00000000020$i',
        'role': 'MEMBER',
        'status': 'ACTIVE',
        'reminders': true,
        'joinedAt': '2026-12-06T06:30:00.000Z',
        'name': name,
        'phone': phone,
      });
    }
    // The list says the demo user owns this Circle; the recorded detail predates the role field.
    return {...circle, 'myRole': circle['myRole'] ?? 'OWNER', 'members': members, 'memberCount': members.length};
  }

  /// Synthetic names for the recipient lookup, so the demo shows a name for any number.
  static Map<String, dynamic> _demoRecipient(String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    final code = j['merchantCode'] as String?;
    if (code != null) return {'name': 'DEMO SHOP ${code.toUpperCase()}', 'account': code.toUpperCase()};
    final phone = (j['recipientPhone'] as String?) ?? '';
    const first = ['ASHA', 'BARAKA', 'NEEMA', 'JUMA', 'REHEMA', 'HAMISI', 'ZAWADI', 'EMMANUEL', 'MWANAIDI', 'SAMWEL'];
    const last = ['MOSHI', 'KIMARO', 'MWAKYUSA', 'NJAU', 'SHAYO', 'MASSAWE', 'LYIMO', 'TEMBA', 'MREMA', 'URIO'];
    final d = phone.replaceAll(RegExp(r'\D'), '');
    final a = d.isEmpty ? 0 : int.parse(d[d.length - 1]);
    final b = d.length < 2 ? 0 : int.parse(d[d.length - 2]);
    final masked = d.length == 12 ? '+255 ${d.substring(3, 5)}• ••• ${d.substring(9)}' : phone;
    return {'name': '${first[a]} ${last[b]}', 'account': masked};
  }

  Map<String, dynamic>? _find(String method, String path) {
    final shape = _shape(path);
    Map<String, dynamic>? byShape;
    // The last recording wins: it reflects the state after every demo action.
    for (final r in _recorded.reversed) {
      if (r['method'] != method) continue;
      if (r['path'] == path) return r;
      byShape ??= _shape(r['path'] as String) == shape ? r : null;
    }
    return byShape;
  }

  static http.Response _json(Object? body, {int status = 200}) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}
