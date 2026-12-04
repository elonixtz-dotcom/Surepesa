/// PushBill ★ models (blueprint §6). A session is a request for another SurePesa user to pay
/// a merchant, agent or verified bill. MVP V2: the call is optional unless risk rules require it;
/// money moves only when the payer authorises with their PIN.
library;

class PushBillSession {
  PushBillSession({
    required this.id,
    required this.reference,
    required this.state,
    required this.role,
    required this.destinationKind,
    required this.destinationLabel,
    required this.amountValue,
    required this.amountFormatted,
    required this.feeFormatted,
    required this.totalFormatted,
    required this.note,
    required this.expiresAt,
    required this.paidTransactionId,
    required this.createdAt,
    this.mode = 'LIVE',
    this.callPolicy = 'REQUIRED',
    this.canReviewWithoutCall = false,
  });

  final String id;
  final String reference;
  final String state;

  /// REQUESTER or PAYER — from the viewer's perspective.
  final String role;
  final String destinationKind;
  final String? destinationLabel;
  final String amountValue;
  final String amountFormatted;

  /// What the payer is charged on top, disclosed before authorisation (null on older backends).
  final String? feeFormatted;
  final String? totalFormatted;
  final String? note;
  final DateTime expiresAt;
  final String? paidTransactionId;
  final DateTime createdAt;

  /// LIVE (at the till, minutes) or STANDARD (in the payer's inbox, up to 48 hours).
  final String mode;

  /// OPTIONAL: the payer may review in app and pay without a call. REQUIRED: risk rules want a call.
  final String callPolicy;

  /// True while the payer can still choose "review and pay" instead of a call.
  final bool canReviewWithoutCall;

  bool get isStandard => mode == 'STANDARD';

  bool get isPayer => role == 'PAYER';
  bool get isTerminal => const {
        'PAID',
        'DECLINED',
        'NO_ANSWER',
        'CALL_FAILED',
        'MISMATCH',
        'EXPIRED',
        'CANCELLED',
        'PAYMENT_FAILED',
      }.contains(state);

  factory PushBillSession.fromJson(Map<String, dynamic> json) {
    final destination = json['destination'] as Map<String, dynamic>? ?? const {};
    final amount = json['amount'] as Map<String, dynamic>? ?? const {};
    final fee = json['fee'] as Map<String, dynamic>?;
    final total = json['total'] as Map<String, dynamic>?;
    return PushBillSession(
      id: json['id'] as String,
      reference: json['reference'] as String,
      state: json['state'] as String,
      role: json['role'] as String,
      destinationKind: destination['kind'] as String? ?? 'MERCHANT_CODE',
      destinationLabel: destination['label'] as String?,
      amountValue: amount['value']?.toString() ?? '0',
      amountFormatted: amount['formatted']?.toString() ?? '',
      feeFormatted: fee?['formatted']?.toString(),
      totalFormatted: total?['formatted']?.toString(),
      note: json['note'] as String?,
      expiresAt: DateTime.parse(json['expiresAt'] as String),
      paidTransactionId: json['paidTransactionId'] as String?,
      createdAt: DateTime.parse(json['createdAt'] as String),
      mode: json['mode'] as String? ?? 'LIVE',
      callPolicy: json['callPolicy'] as String? ?? 'REQUIRED',
      canReviewWithoutCall: json['canReviewWithoutCall'] as bool? ?? false,
    );
  }
}

class PushBillPage {
  PushBillPage({required this.items, required this.next});

  final List<PushBillSession> items;

  /// Pass as `before` to fetch the next page; null when the list is exhausted.
  final String? next;

  factory PushBillPage.fromJson(Map<String, dynamic> json) => PushBillPage(
        items: (json['items'] as List<dynamic>)
            .map((e) => PushBillSession.fromJson(e as Map<String, dynamic>))
            .toList(),
        next: json['next'] as String?,
      );
}
