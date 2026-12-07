import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class PosApiException implements Exception {
  const PosApiException(this.message, {this.status = 0, this.code});
  final String message;
  final int status;
  final String? code;
  @override
  String toString() => message;
}

/// The hosted terminal uses the same-origin API proxy. Local/native development
/// can supply --dart-define=POS_API_BASE_URL=https://... (no credentials).
class PosApi {
  PosApi({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _base = (baseUrl ?? const String.fromEnvironment('POS_API_BASE_URL'))
            .replaceFirst(RegExp(r'/$'), '');
  final http.Client _client;
  final String _base;

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final uri = Uri.parse('$_base/v1/pos$path');
    final headers = <String, String>{
      'accept': 'application/json',
      if (body != null) 'content-type': 'application/json',
      if (token != null) 'authorization': 'Bearer $token',
      if (idempotencyKey != null) 'idempotency-key': idempotencyKey,
    };
    http.Response response;
    try {
      final request = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) request.body = jsonEncode(body);
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const PosApiException(
        'The server has not replied yet. Check activity before retrying.',
      );
    } on http.ClientException {
      throw const PosApiException(
        'Cannot reach the merchant service. Check your connection and try again.',
      );
    }
    dynamic decoded;
    try {
      decoded = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
    } on FormatException {
      throw PosApiException(
        'The merchant service returned an unexpected response. Please retry shortly.',
        status: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded['error'] : null;
      throw PosApiException(
        error is Map && error['message'] is String
            ? error['message'] as String
            : 'The request could not be completed. Please try again.',
        status: response.statusCode,
        code: error is Map ? error['code'] as String? : null,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const PosApiException(
        'The merchant service returned an unexpected response.',
      );
    }
    return decoded;
  }

  void close() => _client.close();
}

abstract class EnrollmentStore {
  Future<Map<String, dynamic>?> read();
  Future<void> write(Map<String, dynamic> enrollment);
  Future<void> clear();
}

/// Persists this browser's enrolled device credential, never the PIN or daily
/// session token. Native production deployment needs OS-backed credential storage.
class BrowserEnrollmentStore implements EnrollmentStore {
  static const _key = 'surepesa.pos.enrollment.v1';
  @override
  Future<Map<String, dynamic>?> read() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, dynamic> enrollment) async {
    final saved = await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(enrollment),
    );
    if (!saved) {
      throw const PosApiException(
        'This browser could not remember the terminal. Allow site storage, then create a new pairing code.',
      );
    }
  }

  @override
  Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
  }
}

class MemoryEnrollmentStore implements EnrollmentStore {
  Map<String, dynamic>? value;
  @override
  Future<Map<String, dynamic>?> read() async => value;
  @override
  Future<void> write(Map<String, dynamic> enrollment) async {
    value = enrollment;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}
