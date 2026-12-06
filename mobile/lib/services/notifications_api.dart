import 'api_client.dart';

class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.read,
    required this.createdAt,
    this.pushBillSessionId,
    this.isLivePushBill = false,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) => AppNotification(
        id: json['id'] as String,
        pushBillSessionId: _sessionId(json['data']),
        isLivePushBill: _sessionId(json['data']) != null && json['data'] is Map && (json['data'] as Map)['mode'] == 'LIVE',
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        read: json['read'] as bool? ?? false,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      );

  // Notification payloads are navigation hints, not payment consent.
  static String? _sessionId(dynamic data) {
    final value = data is Map ? data['pushBillSessionId'] : null;
    return value is String && RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(value) ? value : null;
  }

  final String? pushBillSessionId;
  final bool isLivePushBill;
  final String id;
  final String title;
  final String body;
  final bool read;
  final DateTime createdAt;
}

/// In-app notifications behind the bell icon (/v1/me/notifications).
class NotificationsApi {
  NotificationsApi(this._api);

  final ApiClient _api;

  Future<Map<String, dynamic>> registerPushDevice({
    required String token,
    required String platform,
    String? deviceId,
  }) => _api.post('/v1/me/devices/push', {
    'token': token,
    'platform': platform,
    if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
  });

  Future<void> unregisterPushDevice(String token) =>
      _api.delete('/v1/me/devices/push', body: {'token': token});

  Future<List<AppNotification>> list() async {
    final data = await _api.get('/v1/me/notifications');
    return (data['notifications'] as List<dynamic>)
        .map((e) => AppNotification.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> markAllRead() => _api.post('/v1/me/notifications/read-all', const {});
}
