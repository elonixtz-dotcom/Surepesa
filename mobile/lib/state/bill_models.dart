/// Bills (MVP V2 Local payments): biller catalogue, verified inquiries, saved bills.
library;

import 'payment_models.dart';

Money? _money(Object? j) => j is Map<String, dynamic> ? Money.fromJson(j) : null;

class Biller {
  const Biller({required this.code, required this.name, required this.category, required this.referenceLabel});

  final String code;
  final String name;

  /// ELECTRICITY, WATER, TV, GOVERNMENT, SCHOOL...
  final String category;

  /// What the customer types: "Meter number", "Control number"...
  final String referenceLabel;

  factory Biller.fromJson(Map<String, dynamic> j) => Biller(
        code: j['code'] as String,
        name: j['name'] as String,
        category: j['category'] as String? ?? 'OTHER',
        referenceLabel: j['referenceLabel'] as String? ?? 'Reference',
      );
}

/// The biller's answer to "what is this number?": who it belongs to and what is owed.
class BillInquiry {
  BillInquiry({
    required this.id,
    required this.status,
    required this.biller,
    required this.reference,
    required this.amountType,
    this.beneficiaryName,
    this.description,
    this.amount,
    this.minAmount,
    this.maxAmount,
    this.validUntil,
    this.failureReason,
  });

  final String id;

  /// VERIFIED, REJECTED (unknown number) or EXPIRED.
  final String status;
  final Biller biller;
  final String reference;

  /// FIXED (pay exactly what the biller says) or VARIABLE (payer chooses within min..max).
  final String amountType;
  final String? beneficiaryName;
  final String? description;
  final Money? amount;
  final Money? minAmount;
  final Money? maxAmount;
  final DateTime? validUntil;
  final String? failureReason;

  bool get payable => status == 'VERIFIED';
  bool get fixedAmount => amountType == 'FIXED' && amount != null;

  factory BillInquiry.fromJson(Map<String, dynamic> j) => BillInquiry(
        id: j['id'] as String,
        status: j['status'] as String,
        biller: Biller.fromJson(j['biller'] as Map<String, dynamic>),
        reference: j['reference'] as String,
        amountType: j['amountType'] as String? ?? 'VARIABLE',
        beneficiaryName: j['beneficiaryName'] as String?,
        description: j['description'] as String?,
        amount: _money(j['amount']),
        minAmount: _money(j['minAmount']),
        maxAmount: _money(j['maxAmount']),
        validUntil: j['validUntil'] == null ? null : DateTime.parse(j['validUntil'] as String),
        failureReason: j['failureReason'] as String?,
      );
}

class BillPaymentResult {
  BillPaymentResult({
    required this.status,
    required this.transactionId,
    required this.reference,
    required this.amount,
    required this.fee,
    this.failureReason,
  });

  final String status;
  final String transactionId;
  final String reference;
  final Money amount;
  final Money fee;
  final String? failureReason;

  bool get succeeded => status == 'SUCCESS';

  factory BillPaymentResult.fromJson(Map<String, dynamic> j) => BillPaymentResult(
        status: j['status'] as String,
        transactionId: j['transactionId'] as String,
        reference: j['reference'] as String,
        amount: _money(j['amount']) ?? const Money(value: '0', formatted: ''),
        fee: _money(j['fee']) ?? const Money(value: '0', formatted: ''),
        failureReason: j['failureReason'] as String?,
      );
}

class SavedBill {
  SavedBill({required this.id, required this.biller, required this.reference, this.nickname, this.reminderDay});

  final String id;
  final Biller biller;
  final String reference;
  final String? nickname;
  final int? reminderDay;

  factory SavedBill.fromJson(Map<String, dynamic> j) => SavedBill(
        id: j['id'] as String,
        biller: Biller.fromJson(j['biller'] as Map<String, dynamic>),
        reference: j['reference'] as String,
        nickname: j['nickname'] as String?,
        reminderDay: (j['reminderDay'] as num?)?.toInt(),
      );
}
