import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../core/config.dart';
import 'auth_service.dart';
import 'integrity_service.dart';

class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;

  /// True when the request may or may not have reached the server (timeout, dropped connection).
  bool get isNetwork => status == 0;

  @override
  String toString() => message;
}

/// Authenticated JSON client for the SurePesa API.
class ApiClient {
  ApiClient(this._auth, {http.Client? client}) : _http = client ?? http.Client();

  final AuthService _auth;
  final http.Client _http;

  /// A per-launch request hash that binds this session's login attestation (see _integrityHeaders).
  final String _loginRequestHash = _randomHash();

  static String _randomHash() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// Play Integrity (Android, when configured): bind a payment's attestation to its Idempotency-Key
  /// and the login call (/v1/me) to this session's hash. No-op when integrity is not configured, so
  /// no header is added and the server stays in its pass-through mode.
  Future<Map<String, String>> _integrityHeaders(String method, String path, Map<String, String>? headers) async {
    if (!IntegrityService.instance.configured) return const {};
    String? idempotencyKey;
    if (headers != null) {
      for (final e in headers.entries) {
        if (e.key.toLowerCase() == 'idempotency-key') idempotencyKey = e.value;
      }
    }
    final out = <String, String>{};
    final String requestHash;
    if (idempotencyKey != null) {
      requestHash = idempotencyKey; // payment: bound to the idempotency key
    } else if (method == 'GET' && (path == '/v1/me' || path.startsWith('/v1/me?') || path.startsWith('/v1/me/'))) {
      requestHash = _loginRequestHash; // login gate
      out['X-Integrity-Request-Hash'] = requestHash;
    } else {
      return const {}; // not a gated call
    }
    final token = await IntegrityService.instance.token(requestHash);
    if (token != null) out['X-Integrity-Token'] = token;
    return out;
  }

  /// Called when the API says the account is suspended (code ACCOUNT_SUSPENDED), so the app
  /// can replace everything with the suspension notice.
  void Function(String message)? onSuspended;

  ApiException _error(int status, String code, String message) {
    if (code == 'ACCOUNT_SUSPENDED') onSuspended?.call(message);
    return ApiException(status, code, message);
  }

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) {
    final uri = Uri.parse(path);
    final withQuery = query == null || query.isEmpty ? path : uri.replace(queryParameters: query).toString();
    return _send('GET', withQuery);
  }

  /// [acceptStatuses]: error statuses whose body is a normal result (e.g. 422 for a payment
  /// the rail declined, which still returns the failed transaction).
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body,
          {Map<String, String>? headers, Set<int> acceptStatuses = const {}}) =>
      _send('POST', path, body, headers, acceptStatuses);

  Future<Map<String, dynamic>> delete(String path, {Map<String, dynamic>? body}) => _send('DELETE', path, body);

  Future<Map<String, dynamic>> put(String path, Map<String, dynamic> body) => _send('PUT', path, body);

  /// Uploads raw bytes (e.g. a KYC document photo) with a non-JSON content type.
  Future<Map<String, dynamic>> putBytes(String path, List<int> bytes, String contentType) async {
    final token = await _auth.accessToken();
    final request = http.Request('PUT', Uri.parse('${AppConfig.apiBaseUrl}$path'))
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        'Content-Type': contentType,
      })
      ..bodyBytes = bytes;

    final http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(request).timeout(const Duration(seconds: 60)));
    } catch (_) {
      throw ApiException(0, 'NETWORK_ERROR', 'Cannot reach SurePesa. Check your connection.');
    }
    final data = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      final error = data['error'] as Map<String, dynamic>?;
      throw _error(res.statusCode, error?['code'] as String? ?? 'HTTP_${res.statusCode}',
          error?['message'] as String? ?? 'Request failed');
    }
    return data;
  }

  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body) => _send('PATCH', path, body);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
    Map<String, String>? headers,
    Set<int> acceptStatuses = const {},
  ]) async {
    final token = await _auth.accessToken();
    final integrity = await _integrityHeaders(method, path, headers);
    final request = http.Request(method, Uri.parse('${AppConfig.apiBaseUrl}$path'))
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        ...?headers,
        ...integrity,
      });
    if (body != null) request.body = jsonEncode(body);

    final http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 30)),
      );
    } catch (_) {
      throw ApiException(0, 'NETWORK_ERROR', 'Cannot reach SurePesa. Check your connection.');
    }

    final data = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400 && !(acceptStatuses.contains(res.statusCode) && data['error'] == null)) {
      final error = data['error'] as Map<String, dynamic>?;
      final code = error?['code'] as String? ?? 'HTTP_${res.statusCode}';
      var message = error?['message'] as String? ?? 'Request failed';
      // Validation errors say "Invalid request"; the field message is the useful part.
      if (code == 'VALIDATION_ERROR') message = _firstFieldError(error?['details']) ?? message;
      throw _error(res.statusCode, code, message);
    }
    return data;
  }

  /// Picks the first message out of a zod `flatten()` result.
  static String? _firstFieldError(Object? details) {
    if (details is! Map<String, dynamic>) return null;
    final fields = details['fieldErrors'];
    if (fields is Map<String, dynamic>) {
      for (final messages in fields.values) {
        if (messages is List && messages.isNotEmpty) return messages.first.toString();
      }
    }
    final form = details['formErrors'];
    if (form is List && form.isNotEmpty) return form.first.toString();
    return null;
  }
}
