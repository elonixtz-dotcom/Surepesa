/// Where the customer stands with identity verification (GET /v1/kyc/status).
class KycStatusView {
  KycStatusView({
    required this.kycStatus,
    required this.kycTier,
    required this.perTransactionLimit,
    required this.dailyLimit,
    required this.canUpgrade,
    this.submission,
  });

  factory KycStatusView.fromJson(Map<String, dynamic> j) {
    final limits = j['limits'] as Map<String, dynamic>;
    final s = j['submission'] as Map<String, dynamic>?;
    return KycStatusView(
      kycStatus: j['kycStatus'] as String,
      kycTier: j['kycTier'] as String,
      perTransactionLimit: limits['perTransaction'] as String,
      dailyLimit: limits['daily'] as String,
      canUpgrade: j['canUpgrade'] as bool? ?? false,
      submission: s == null ? null : KycSubmissionView.fromJson(s),
    );
  }

  final String kycStatus; // NOT_STARTED, PENDING, APPROVED, REJECTED
  final String kycTier; // TIER_0, TIER_1, TIER_2
  final String perTransactionLimit; // TZS minor units
  final String dailyLimit;
  final bool canUpgrade;
  final KycSubmissionView? submission;

  bool get awaitingSelfie => submission?.stage == 'AWAITING_SELFIE';
  bool get inReview => submission?.status == 'PENDING' && (submission?.stage == 'IN_REVIEW' || submission?.stage == 'DETAILS');
}

class KycSubmissionView {
  KycSubmissionView({
    required this.id,
    required this.status,
    required this.stage,
    required this.idType,
    required this.idNumber,
    required this.selfieAttemptsLeft,
    required this.checks,
    this.rejectionReason,
  });

  factory KycSubmissionView.fromJson(Map<String, dynamic> j) => KycSubmissionView(
        id: j['id'] as String,
        status: j['status'] as String,
        stage: j['stage'] as String,
        idType: j['idType'] as String,
        idNumber: j['idNumber'] as String,
        selfieAttemptsLeft: j['selfieAttemptsLeft'] as int? ?? 0,
        rejectionReason: j['rejectionReason'] as String?,
        checks: {
          for (final c in (j['checks'] as List<dynamic>? ?? const []))
            (c as Map<String, dynamic>)['kind'] as String: c['status'] as String,
        },
      );

  final String id;
  final String status;
  final String stage; // DETAILS, AWAITING_SELFIE, IN_REVIEW, DECIDED
  final String idType;
  final String idNumber; // masked for NIDA
  final int selfieAttemptsLeft;
  final String? rejectionReason;

  /// Latest verdict per check, e.g. {'NIDA_LOOKUP': 'PASSED', 'LIVENESS': 'FAILED'}.
  final Map<String, String> checks;
}

class NidaResult {
  NidaResult({required this.submissionId, required this.outcome, required this.message});

  factory NidaResult.fromJson(Map<String, dynamic> j) => NidaResult(
        submissionId: j['submissionId'] as String,
        outcome: j['outcome'] as String,
        message: j['message'] as String? ?? '',
      );

  final String submissionId;
  final String outcome; // SELFIE_REQUIRED, or IN_REVIEW when NIDA did not match (an officer reviews; the customer may correct and retry)
  final String message;

  bool get selfieRequired => outcome == 'SELFIE_REQUIRED';
}

class SelfieResult {
  SelfieResult({required this.outcome, this.message, this.attemptsLeft});

  factory SelfieResult.fromJson(Map<String, dynamic> j) => SelfieResult(
        outcome: j['outcome'] as String,
        message: j['message'] as String?,
        attemptsLeft: j['attemptsLeft'] as int?,
      );

  final String outcome; // APPROVED, IN_REVIEW, RETRY
  final String? message;
  final int? attemptsLeft;
}
