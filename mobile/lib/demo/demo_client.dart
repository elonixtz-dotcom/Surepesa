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
    return {...circle, 'members': members, 'memberCount': members.length};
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
