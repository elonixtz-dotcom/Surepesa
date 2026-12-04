import '../state/pushbill_models.dart';
import 'api_client.dart';
import 'payments_api.dart';

/// PushBill ★ endpoints (/v1/pushbills). Money moves only in [authorize], with the payer's PIN.
class PushBillApi {
  PushBillApi(this._api);

  final ApiClient _api;

  /// [destination] is the merchant code / QR token / agent number, or for CONTROL_NUMBER the id
  /// of a verified bill inquiry. [amount] may be omitted for a fixed-amount bill.
  Future<PushBillSession> create({
    required String destinationKind,
    required String destination,
    String? payerPhone,
    String? payerUserId,
    String? amount,
    String? note,
    String mode = 'LIVE',
    int? validityHours,
  }) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills', {
        'destinationKind': destinationKind,
        'destination': destination,
        if (payerPhone != null) 'payerPhone': payerPhone,
        if (payerUserId != null) 'payerUserId': payerUserId,
        if (amount != null && amount.isNotEmpty) 'amount': amount,
        if (note != null && note.isNotEmpty) 'note': note,
        'mode': mode,
        if (mode == 'STANDARD' && validityHours != null) 'validityHours': validityHours,
      }, headers: {'Idempotency-Key': newIdempotencyKey()}));

  /// Open requests where the signed-in user is the payer.
  Future<List<PushBillSession>> incoming() async {
    final data = await _api.get('/v1/pushbills/incoming');
    return (data['items'] as List<dynamic>).map((e) => PushBillSession.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Payer checked the verified details in app and goes straight to the PIN (no call).
  Future<PushBillSession> review(String id) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/review', const {}));

  Future<PushBillPage> list({String? before, int limit = 20}) async => PushBillPage.fromJson(
        await _api.get('/v1/pushbills', query: {'limit': '$limit', if (before != null) 'before': before}),
      );

  Future<PushBillSession> get(String id) async =>
      PushBillSession.fromJson(await _api.get('/v1/pushbills/${Uri.encodeComponent(id)}'));

  Future<PushBillSession> accept(String id) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/accept', const {}));

  Future<PushBillSession> decline(String id) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/decline', const {}));

  Future<PushBillSession> cancel(String id) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/cancel', const {}));

  Future<PushBillSession> startCall(String id) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/call', const {}));

  Future<PushBillSession> confirm(String id, {required String result, String method = 'IN_APP'}) async =>
      PushBillSession.fromJson(await _api.post('/v1/pushbills/${Uri.encodeComponent(id)}/confirm', {
        'result': result,
        'method': method,
      }));

  /// The payer's authorisation, after the call. Keep the same [idempotencyKey] across retries.
  Future<PushBillSession> authorize(String id, {required String pin, required String idempotencyKey}) async =>
      PushBillSession.fromJson(await _api.post(
        '/v1/pushbills/${Uri.encodeComponent(id)}/authorize',
        {'pin': pin},
        headers: {'Idempotency-Key': idempotencyKey},
      ));
}
