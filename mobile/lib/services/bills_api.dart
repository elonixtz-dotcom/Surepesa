import '../state/bill_models.dart';
import 'api_client.dart';

/// Bills endpoints (/v1/bills): look a bill up first, then pay the verified inquiry.
class BillsApi {
  BillsApi(this._api);

  final ApiClient _api;

  Future<List<Biller>> billers() async {
    final data = await _api.get('/v1/bills/billers');
    return (data['items'] as List<dynamic>).map((e) => Biller.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Asks the biller who the number belongs to and what is owed. Moves no money.
  Future<BillInquiry> inquire(String billerCode, String reference) async =>
      BillInquiry.fromJson(await _api.post('/v1/bills/inquiries', {'billerCode': billerCode, 'reference': reference}));

  /// Pays a verified inquiry. Keep the same [idempotencyKey] across retries of one attempt.
  /// [amount] is a decimal string ("15000") and only needed when the bill is not fixed.
  Future<BillPaymentResult> pay({
    required String inquiryId,
    required String pin,
    required String idempotencyKey,
    String? amount,
  }) async {
    // A 422 with no error body is a payment the biller declined: still a result to show.
    return BillPaymentResult.fromJson(await _api.post(
      '/v1/bills/payments',
      {'inquiryId': inquiryId, 'pin': pin, if (amount != null) 'amount': amount},
      headers: {'Idempotency-Key': idempotencyKey},
      acceptStatuses: const {422},
    ));
  }

  Future<List<SavedBill>> saved() async {
    final data = await _api.get('/v1/bills/saved');
    return (data['items'] as List<dynamic>).map((e) => SavedBill.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<SavedBill> save({required String billerCode, required String reference, String? nickname, int? reminderDay}) async =>
      SavedBill.fromJson(await _api.post('/v1/bills/saved', {
        'billerCode': billerCode,
        'reference': reference,
        if (nickname != null && nickname.isNotEmpty) 'nickname': nickname,
        if (reminderDay != null) 'reminderDay': reminderDay,
      }));

  Future<void> deleteSaved(String id) => _api.delete('/v1/bills/saved/${Uri.encodeComponent(id)}');
}
