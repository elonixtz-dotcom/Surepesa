/// Rotating savings in a Circle (vikoba / merry-go-round): everyone pays the same amount each
/// round, and the whole pot goes to one member per round, in the order everyone accepted.
class RotationSummary {
  RotationSummary({
    required this.id,
    required this.payNumber,
    required this.status,
    required this.contributionMinor,
    required this.potMinor,
    required this.currencyCode,
    required this.frequency,
    required this.members,
    required this.currentRound,
    required this.heldMinor,
  });

  final String id;
  final String payNumber;
  final String status;
  final String contributionMinor;
  final String potMinor;
  final String currencyCode;
  final String frequency;
  final int members;
  final int currentRound;
  final String heldMinor;

  bool get isOpen => status == 'PENDING_ACCEPTANCE' || status == 'ACTIVE';

  factory RotationSummary.fromJson(Map<String, dynamic> j) => RotationSummary(
        id: j['id'] as String,
        payNumber: j['payNumber'] as String,
        status: j['status'] as String,
        contributionMinor: j['contributionMinor'] as String,
        potMinor: j['potMinor'] as String,
        currencyCode: j['currencyCode'] as String,
        frequency: j['frequency'] as String,
        members: j['members'] as int,
        currentRound: j['currentRound'] as int,
        heldMinor: j['heldMinor'] as String,
      );
}

class RotationMember {
  RotationMember({required this.position, required this.userId, required this.accepted, this.name, this.phone});

  final int position;
  final String userId;
  final bool accepted;
  final String? name;
  final String? phone;

  factory RotationMember.fromJson(Map<String, dynamic> j) => RotationMember(
        position: j['position'] as int,
        userId: j['userId'] as String,
        accepted: j['accepted'] as bool,
        name: j['name'] as String?,
        phone: j['phone'] as String?,
      );
}

class RotationPayment {
  RotationPayment({required this.userId, required this.amountMinor, required this.paidAt, required this.reference, this.name});

  final String userId;
  final String? name;
  final String amountMinor;
  final DateTime paidAt;
  final String reference;

  factory RotationPayment.fromJson(Map<String, dynamic> j) => RotationPayment(
        userId: j['userId'] as String,
        name: j['name'] as String?,
        amountMinor: j['amountMinor'] as String,
        paidAt: DateTime.parse(j['paidAt'] as String),
        reference: j['reference'] as String,
      );
}

class RotationOwing {
  RotationOwing({required this.userId, required this.late, this.name});

  final String userId;
  final String? name;
  final bool late;

  factory RotationOwing.fromJson(Map<String, dynamic> j) =>
      RotationOwing(userId: j['userId'] as String, name: j['name'] as String?, late: j['late'] as bool);
}

class RotationRound {
  RotationRound({
    required this.number,
    required this.status,
    required this.dueDate,
    required this.recipientUserId,
    required this.collectedMinor,
    required this.payments,
    required this.outstanding,
    this.recipientName,
    this.payoutReference,
    this.paidOutAt,
  });

  final int number;
  final String status; // UPCOMING, COLLECTING, PAID_OUT
  final DateTime dueDate;
  final String recipientUserId;
  final String? recipientName;
  final String collectedMinor;
  final String? payoutReference;
  final DateTime? paidOutAt;
  final List<RotationPayment> payments;
  final List<RotationOwing> outstanding;

  factory RotationRound.fromJson(Map<String, dynamic> j) {
    final recipient = j['recipient'] as Map<String, dynamic>;
    return RotationRound(
      number: j['number'] as int,
      status: j['status'] as String,
      dueDate: DateTime.parse(j['dueDate'] as String),
      recipientUserId: recipient['userId'] as String,
      recipientName: recipient['name'] as String?,
      collectedMinor: j['collectedMinor'] as String,
      payoutReference: j['payoutReference'] as String?,
      paidOutAt: j['paidOutAt'] == null ? null : DateTime.parse(j['paidOutAt'] as String),
      payments: (j['payments'] as List<dynamic>).map((e) => RotationPayment.fromJson(e as Map<String, dynamic>)).toList(),
      outstanding: (j['outstanding'] as List<dynamic>).map((e) => RotationOwing.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }
}

class RotationDetail {
  RotationDetail({
    required this.id,
    required this.circleId,
    required this.circleName,
    required this.payNumber,
    required this.status,
    required this.contributionMinor,
    required this.potMinor,
    required this.currencyCode,
    required this.frequency,
    required this.currentRound,
    required this.heldMinor,
    required this.createdById,
    required this.myPosition,
    required this.iAccepted,
    required this.iPaidThisRound,
    required this.order,
    required this.rounds,
    this.acceptBy,
    this.remindAgainAt,
  });

  final String id;
  final String circleId;
  final String circleName;
  final String payNumber;
  final String status;
  final String contributionMinor;
  final String potMinor;
  final String currencyCode;
  final String frequency;
  final int currentRound;
  final String heldMinor;
  final String createdById;
  final int? myPosition;
  final bool iAccepted;
  final bool iPaidThisRound;
  final List<RotationMember> order;
  final List<RotationRound> rounds;

  /// Last moment to agree, while the rotation is waiting for members; it is called off after.
  final DateTime? acceptBy;

  /// When the organiser can send the next reminder; null means now.
  final DateTime? remindAgainAt;

  bool get isPending => status == 'PENDING_ACCEPTANCE';
  bool get isActive => status == 'ACTIVE';
  bool get isCompleted => status == 'COMPLETED';
  bool get amIn => myPosition != null;

  RotationRound? get current => currentRound < 1 || currentRound > rounds.length ? null : rounds[currentRound - 1];

  factory RotationDetail.fromJson(Map<String, dynamic> j) {
    final me = j['me'] as Map<String, dynamic>;
    final circle = j['circle'] as Map<String, dynamic>;
    return RotationDetail(
      id: j['id'] as String,
      circleId: circle['id'] as String,
      circleName: circle['name'] as String,
      payNumber: j['payNumber'] as String,
      status: j['status'] as String,
      contributionMinor: j['contributionMinor'] as String,
      potMinor: j['potMinor'] as String,
      currencyCode: j['currencyCode'] as String,
      frequency: j['frequency'] as String,
      currentRound: j['currentRound'] as int,
      heldMinor: j['heldMinor'] as String,
      createdById: j['createdById'] as String,
      myPosition: me['position'] as int?,
      iAccepted: me['accepted'] as bool,
      iPaidThisRound: me['paidCurrentRound'] as bool,
      order: (j['order'] as List<dynamic>).map((e) => RotationMember.fromJson(e as Map<String, dynamic>)).toList(),
      rounds: (j['rounds'] as List<dynamic>).map((e) => RotationRound.fromJson(e as Map<String, dynamic>)).toList(),
      acceptBy: j['acceptBy'] == null ? null : DateTime.parse(j['acceptBy'] as String).toLocal(),
      remindAgainAt: j['remindAgainAt'] == null ? null : DateTime.parse(j['remindAgainAt'] as String).toLocal(),
    );
  }
}
