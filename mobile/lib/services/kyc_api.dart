import '../state/kyc_models.dart';
import 'api_client.dart';

/// Identity verification (/v1/kyc).
///
/// Automated path: NIDA number check → short selfie session → selfie upload (liveness and
/// face match). Fallback path: a document photo reviewed by SurePesa staff.
class KycApi {
  KycApi(this._api);

  final ApiClient _api;

  Future<KycStatusView> status() async => KycStatusView.fromJson(await _api.get('/v1/kyc/status'));

  Future<NidaResult> verifyNida({
    required String firstName,
    String? middleName,
    required String lastName,
    required DateTime dateOfBirth,
    required String nin,
  }) async {
    final dob = '${dateOfBirth.year.toString().padLeft(4, '0')}-'
        '${dateOfBirth.month.toString().padLeft(2, '0')}-${dateOfBirth.day.toString().padLeft(2, '0')}';
    return NidaResult.fromJson(await _api.post('/v1/kyc/nida', {
      'firstName': firstName,
      if (middleName != null && middleName.isNotEmpty) 'middleName': middleName,
      'lastName': lastName,
      'dateOfBirth': dob,
      'nin': nin,
    }));
  }

  /// A 5-minute session; the selfie must be uploaded with its nonce.
  Future<String> startSelfieSession(String submissionId) async {
    final data = await _api.post('/v1/kyc/submissions/${Uri.encodeComponent(submissionId)}/liveness-session', {});
    return data['nonce'] as String;
  }

  Future<SelfieResult> uploadSelfie(String submissionId, String nonce, List<int> bytes, String mimeType) async =>
      SelfieResult.fromJson(await _api.putBytes(
        '/v1/kyc/submissions/${Uri.encodeComponent(submissionId)}/selfie?nonce=${Uri.encodeQueryComponent(nonce)}',
        bytes,
        mimeType,
      ));

  // ── Document fallback (passport, driving licence, voter ID) ──

  Future<String> createSubmission({
    required String fullName,
    required String idType,
    required String idNumber,
    DateTime? dateOfBirth,
  }) async {
    final data = await _api.post('/v1/kyc/submissions', {
      'fullName': fullName,
      'idType': idType,
      'idNumber': idNumber,
      if (dateOfBirth != null) 'dateOfBirth': dateOfBirth.toIso8601String(),
    });
    return data['id'] as String;
  }

  Future<void> uploadDocument(String submissionId, String type, List<int> bytes, String mimeType) =>
      _api.putBytes('/v1/kyc/submissions/${Uri.encodeComponent(submissionId)}/documents/$type', bytes, mimeType);
}
