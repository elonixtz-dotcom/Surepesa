import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../core/config.dart';

class AuthException implements Exception {
  AuthException(this.message, {this.sessionExpired = false});
  final String message;
  final bool sessionExpired;
  @override
  String toString() => message;
}

/// Talks to Neon Auth (Managed Better Auth) over its REST endpoints.
///
/// Sign-in returns a long-lived session cookie, which is kept in the device's secure
/// storage. API calls use a short-lived (15 min) JWT minted from that session via
/// `/token`. The JWT is cached in memory and refreshed shortly before it expires.
///
/// In a browser the session cookie is HttpOnly and managed by the browser itself (same-origin
/// through the /auth proxy), so only a marker that a session exists is stored.
class AuthService {
  AuthService({FlutterSecureStorage? storage, http.Client? client})
      : _storage = storage ?? const FlutterSecureStorage(),
        _http = client ?? http.Client();

  static const _cookieKey = 'neon_auth_session_cookie';
  static const _browserSession = 'browser';
  static final _sessionCookie = RegExp(r'(__Secure-neon-auth\.[A-Za-z0-9_.\-]+)=([^;,\s]+)');

  final FlutterSecureStorage _storage;
  final http.Client _http;
  String? _cookie;
  String? _jwt;
  DateTime? _jwtExpiresAt;

  Uri _uri(String path) => Uri.parse('${AppConfig.authBaseUrl}/$path');

  /// Restores a session saved on a previous launch.
  Future<bool> restore() async {
    _cookie = await _storage.read(key: _cookieKey);
    return _cookie != null;
  }

  Future<void> signUp({required String name, required String email, required String password}) =>
      _authenticate('sign-up/email', {'name': name, 'email': email, 'password': password});

  Future<void> signIn({required String email, required String password}) =>
      _authenticate('sign-in/email', {'email': email, 'password': password});

  /// Sends the password-reset email through Neon Auth. Succeeds silently for unknown
  /// addresses so the screen can always show the same confirmation.
  Future<void> requestPasswordReset(String email) async {
    final res = await _http
        .post(_uri('request-password-reset'),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode({'email': email}))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw AuthException(_errorMessage(res));
  }

  Future<void> _authenticate(String path, Map<String, String> body) async {
    final res = await _http
        .post(_uri(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw AuthException(_errorMessage(res));
    // The SurePesa /auth proxy hands back the API JWT with the sign-in, saving a /token call.
    final jwt = res.headers['set-auth-jwt'];
    _jwt = jwt;
    _jwtExpiresAt = jwt == null ? null : _expiryOf(jwt);
    if (kIsWeb) {
      _cookie = _browserSession;
      await _storage.write(key: _cookieKey, value: _cookie);
      return;
    }

    // package:http joins repeated Set-Cookie headers with commas; pick out Neon Auth cookies.
    final matches = _sessionCookie.allMatches(res.headers['set-cookie'] ?? '');
    if (matches.isEmpty) {
      throw AuthException('Signed in, but no session was returned. Please try again.');
    }
    _cookie = matches.map((m) => '${m.group(1)}=${m.group(2)}').join('; ');
    await _storage.write(key: _cookieKey, value: _cookie);
  }

  /// A valid JWT for the SurePesa API.
  Future<String> accessToken() async {
    final now = DateTime.now();
    if (_jwt != null && _jwtExpiresAt!.isAfter(now.add(const Duration(seconds: 60)))) return _jwt!;
    if (_cookie == null) throw AuthException('Please sign in', sessionExpired: true);

    final res = await _http
        .get(_uri('token'), headers: kIsWeb ? const {} : {'Cookie': _cookie!})
        .timeout(const Duration(seconds: 30));
    final token = res.statusCode == 200
        ? (jsonDecode(res.body) as Map<String, dynamic>)['token'] as String?
        : null;
    if (token == null) {
      await _clear();
      throw AuthException('Your session has expired. Please sign in again.', sessionExpired: true);
    }
    _jwt = token;
    _jwtExpiresAt = _expiryOf(token);
    return token;
  }

  Future<void> signOut() async {
    final cookie = _cookie;
    await _clear();
    if (cookie == null) return;
    // Best effort: Better Auth requires a trusted Origin for sign-out; localhost is pre-approved.
    try {
      await _http
          .post(
            _uri('sign-out'),
            // Browsers send the cookie and Origin themselves and refuse to let code set them.
            headers: kIsWeb
                ? const {'Content-Type': 'application/json'}
                : {'Cookie': cookie, 'Origin': 'http://localhost', 'Content-Type': 'application/json'},
            body: '{}',
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<void> _clear() async {
    _cookie = null;
    _jwt = null;
    _jwtExpiresAt = null;
    await _storage.delete(key: _cookieKey);
  }

  static DateTime _expiryOf(String jwt) {
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.')[1]))));
      return DateTime.fromMillisecondsSinceEpoch((payload['exp'] as int) * 1000);
    } catch (_) {
      return DateTime.now().add(const Duration(minutes: 5));
    }
  }

  static String _errorMessage(http.Response res) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];

        // Neon/Better Auth and the SurePesa proxy can wrap the useful error under
        // `error`; older handling only understood a root-level `message`, turning
        // structured failures into an unhelpful generic 500 toast.
        if (res.statusCode < 500) {
          final message = _stringValue(decoded['message']) ??
              (error is Map<String, dynamic> ? _stringValue(error['message']) : null);
          if (message != null) return message;
        }

        // Never display raw server error text for 5xx responses. Include a request
        // identifier or safe machine code when provided so support can trace it.
        final errorCode = _safeErrorCode(decoded['code']) ??
            (error is Map<String, dynamic> ? _safeErrorCode(error['code']) : null);
        final requestId = _requestId(res.headers);
        final details = [
          if (errorCode != null) 'Code: $errorCode',
          if (requestId != null) 'Reference: $requestId',
        ];
        final reference = details.isEmpty ? '' : ' ${details.join(' · ')}.';
        return 'Authentication service is temporarily unavailable (HTTP ${res.statusCode}). Please try again.$reference';
      }
    } catch (_) {}
    if (res.statusCode >= 500) {
      final requestId = _requestId(res.headers);
      final reference = requestId == null ? '' : ' Reference: $requestId.';
      return 'Sign-in service is unavailable (HTTP ${res.statusCode}). Please try again.$reference';
    }
    return 'Something went wrong (${res.statusCode}). Please try again.';
  }

  static String? _stringValue(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty ? null : text;
  }

  static String? _requestId(Map<String, String> headers) {
    for (final name in const ['x-request-id', 'request-id', 'x-vercel-id', 'cf-ray']) {
      final value = _stringValue(headers[name]);
      if (value != null && RegExp(r'^[A-Za-z0-9._-]{1,100}$').hasMatch(value)) return value;
    }
    return null;
  }

  static String? _safeErrorCode(Object? value) {
    final code = _stringValue(value);
    return code != null && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(code) ? code : null;
  }
}
