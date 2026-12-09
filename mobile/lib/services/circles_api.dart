import '../state/circle_models.dart';
import '../state/rotation_models.dart';
import 'api_client.dart';

/// Circles endpoints: tracking-only goals and simulated ledger-backed funded goals.
class CirclesApi {
  CirclesApi(this._api);

  final ApiClient _api;

  Future<List<CircleSummary>> list() async {
    final data = await _api.get('/v1/circles');
    return (data['items'] as List<dynamic>)
        .map((e) => CircleSummary.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<CircleInvitationView>> myInvitations() async {
    final data = await _api.get('/v1/circles/invitations');
    return (data['items'] as List<dynamic>)
        .map((e) => CircleInvitationView.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> acceptInvitation(String token) =>
      _api.post('/v1/circles/invitations/${Uri.encodeComponent(token)}/accept', const {});

  Future<void> declineInvitation(String token) =>
      _api.post('/v1/circles/invitations/${Uri.encodeComponent(token)}/decline', const {});

  Future<CircleSummary> create({
    required String name,
    required String type,
    String? purpose,
    String? targetAmountMinor,
    String? targetDate,
  }) async =>
      CircleSummary.fromJson(await _api.post('/v1/circles', {
        'name': name,
        'type': type,
        if (purpose != null && purpose.isNotEmpty) 'purpose': purpose,
        if (targetAmountMinor != null) 'targetAmount': targetAmountMinor,
        if (targetDate != null) 'targetDate': targetDate,
      }));

  Future<CircleDetail> get(String id) async =>
      CircleDetail.fromJson(await _api.get('/v1/circles/${Uri.encodeComponent(id)}'));

  Future<CircleProgress> progress(String id) async =>
      CircleProgress.fromJson(await _api.get('/v1/circles/${Uri.encodeComponent(id)}/progress'));

  Future<void> invite(String id, String inviteePhone) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/invitations', {'inviteePhone': inviteePhone});

  Future<Map<String, dynamic>> createFundedGoal(String id, {
    required String title,
    required String targetAmountMinor,
    required String dueDate,
    String? expectedPerMemberMinor,
    String contributionModel = 'EQUAL',
    int? planPeriods,
    List<Map<String, String>> commitments = const [],
    required String releasePolicy,
    List<String> approverUserIds = const [],
  }) => _api.post('/v1/circles/${Uri.encodeComponent(id)}/funded-goals', {
    'title': title,
    'targetAmount': targetAmountMinor,
    'dueDate': dueDate,
    if (expectedPerMemberMinor != null) 'expectedPerMember': expectedPerMemberMinor,
    'contributionModel': contributionModel,
    if (planPeriods != null) 'planPeriods': planPeriods,
    if (commitments.isNotEmpty) 'commitments': commitments,
    'frequency': contributionModel == 'GROUP_LUMP_SUM' ? 'ONCE' : 'MONTHLY',
    'releasePolicy': releasePolicy,
    if (approverUserIds.isNotEmpty) 'approverUserIds': approverUserIds,
  });

  Future<Map<String, dynamic>> goalFunding(String goalId) =>
      _api.get('/v1/circles/goals/${Uri.encodeComponent(goalId)}/funding');

  Future<void> acceptGoalPolicy(String goalId, {required int policyVersion}) async {
    await _api.post('/v1/circles/goals/${Uri.encodeComponent(goalId)}/accept-policy', {'policyVersion': policyVersion});
  }

  Future<Map<String, dynamic>> fundGoal(String goalId, {
    required String amountMinor, required String pin, required String idempotencyKey,
  }) => _api.post('/v1/circles/goals/${Uri.encodeComponent(goalId)}/contribute',
      {'amount': amountMinor, 'pin': pin}, headers: {'Idempotency-Key': idempotencyKey});

  Future<Map<String, dynamic>> requestWithdrawal(String goalId, {
    required String amountMinor, required String destination,
    String? merchantCode, String? reason,
  }) => _api.post('/v1/circles/goals/${Uri.encodeComponent(goalId)}/withdrawals', {
    'amount': amountMinor, 'destination': destination,
    if (merchantCode != null) 'merchantCode': merchantCode,
    if (reason != null) 'reason': reason,
  });

  Future<Map<String, dynamic>> decideWithdrawal(String id, {required bool approve}) =>
      _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(id)}/${approve ? 'approve' : 'reject'}', const {});

  Future<Map<String, dynamic>> executeWithdrawal(String id, {required String pin}) =>
      _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(id)}/execute', {'pin': pin});

  Future<Map<String, dynamic>> cancelWithdrawal(String id) =>
      _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(id)}/cancel', const {});

  Future<void> addGoal(
    String id, {
    required String title,
    required String targetAmountMinor,
    String? dueDate,
    String? expectedPerMemberMinor,
    String? frequency,
  }) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/goals', {
        'title': title,
        'targetAmount': targetAmountMinor,
        if (dueDate != null) 'dueDate': dueDate,
        if (expectedPerMemberMinor != null) 'expectedPerMember': expectedPerMemberMinor,
        if (frequency != null) 'frequency': frequency,
      });

  Future<String> contribute(
    String id, {
    required String amountMinor,
    String? goalId,
    String? note,
    String? externalRef,
  }) async {
    final data = await _api.post('/v1/circles/${Uri.encodeComponent(id)}/contributions', {
      'amount': amountMinor,
      if (goalId != null) 'goalId': goalId,
      if (note != null && note.isNotEmpty) 'note': note,
      if (externalRef != null && externalRef.isNotEmpty) 'externalRef': externalRef,
    });
    return data['verification'] as String? ?? 'UNVERIFIED';
  }

  String _disputesPath(String goalId) =>
      '/v1/circles/goals/${Uri.encodeComponent(goalId)}/disputes';

  Future<List<Map<String, dynamic>>> goalDisputes(String goalId) async {
    final data = await _api.get(_disputesPath(goalId));
    return (data['items'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> raiseDispute(String goalId, String reason) =>
      _api.post(_disputesPath(goalId), {'reason': reason});

  Future<Map<String, dynamic>> withdrawDispute(String goalId, String disputeId) =>
      _api.post('${_disputesPath(goalId)}/${Uri.encodeComponent(disputeId)}/withdraw', const {});

  Future<Map<String, dynamic>> proposeDisputeResolution(String goalId, String disputeId, String terms) =>
      _api.post('${_disputesPath(goalId)}/${Uri.encodeComponent(disputeId)}/resolutions', {'terms': terms});

  Future<Map<String, dynamic>> decideDisputeResolution(String goalId, String disputeId, String resolutionId, {required bool accept}) =>
      _api.post('${_disputesPath(goalId)}/${Uri.encodeComponent(disputeId)}/resolutions/${Uri.encodeComponent(resolutionId)}/decide',
        {'decision': accept ? 'ACCEPT' : 'REJECT'});

  String _settlementsPath(String goalId) =>
      '/v1/circles/goals/${Uri.encodeComponent(goalId)}/settlements';

  Future<List<Map<String, dynamic>>> goalSettlements(String goalId) async {
    final data = await _api.get(_settlementsPath(goalId));
    return (data['items'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> proposeSettlement(String goalId, String reason, List<Map<String, String>> allocations) =>
      _api.post(_settlementsPath(goalId), {'reason': reason, 'allocations': allocations});

  Future<Map<String, dynamic>> decideSettlement(String goalId, String agreementId, {required bool accept}) =>
      _api.post('${_settlementsPath(goalId)}/${Uri.encodeComponent(agreementId)}/decide',
        {'decision': accept ? 'ACCEPT' : 'REJECT'});

  Future<Map<String, dynamic>> cancelSettlement(String goalId, String agreementId) =>
      _api.post('${_settlementsPath(goalId)}/${Uri.encodeComponent(agreementId)}/cancel', const {});

  Future<Map<String, dynamic>> requestSettlementEscalation(String goalId, String agreementId, String reason) =>
      _api.post('${_settlementsPath(goalId)}/${Uri.encodeComponent(agreementId)}/escalations', {'reason': reason});

  Future<Map<String, dynamic>> settlementRecovery(String goalId, String agreementId) =>
      _api.get('${_settlementsPath(goalId)}/${Uri.encodeComponent(agreementId)}/recovery');

  Future<Map<String, dynamic>> requestSettlementWithdrawal(String goalId, String agreementId) =>
      _api.post('${_settlementsPath(goalId)}/${Uri.encodeComponent(agreementId)}/withdrawal', const {});

  Future<Map<String, dynamic>> exitSettlement(String id) =>
      _api.get('/v1/circles/${Uri.encodeComponent(id)}/exit-settlement');

  Future<Map<String, dynamic>> requestExit(String id, String reason) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/exit-requests', {'reason': reason});

  Future<Map<String, dynamic>> resolveExit(String id, String requestId, {required bool complete}) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/exit-requests/${Uri.encodeComponent(requestId)}/resolve',
        {'action': complete ? 'COMPLETE' : 'CANCEL'});

  Future<void> leave(String id) => _api.post('/v1/circles/${Uri.encodeComponent(id)}/leave', const {});

  Future<void> setMemberRole(String id, String userId, String role) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}/role', {'role': role});

  Future<void> removeMember(String id, String userId) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}/remove', const {});

  Future<void> archive(String id) =>
      _api.patch('/v1/circles/${Uri.encodeComponent(id)}', {'archive': true}).then((_) {});

  // ─── Rotating savings (vikoba) ───

  Future<List<RotationSummary>> rotations(String circleId) async {
    final data = await _api.get('/v1/circles/${Uri.encodeComponent(circleId)}/rotations');
    return (data['items'] as List<dynamic>).map((e) => RotationSummary.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<RotationDetail> rotation(String rotationId) async =>
      RotationDetail.fromJson(await _api.get('/v1/circles/rotations/${Uri.encodeComponent(rotationId)}'));

  /// [order] is user ids in payout order: the first receives round 1.
  Future<Map<String, dynamic>> createRotation(
    String circleId, {
    required String contributionMinor,
    required String frequency,
    required String startDate,
    required List<String> order,
  }) =>
      _api.post('/v1/circles/${Uri.encodeComponent(circleId)}/rotations', {
        'contributionAmount': contributionMinor,
        'frequency': frequency,
        'startDate': startDate,
        'order': order,
      });

  Future<void> acceptRotation(String rotationId) =>
      _api.post('/v1/circles/rotations/${Uri.encodeComponent(rotationId)}/accept', const {});

  Future<void> cancelRotation(String rotationId) =>
      _api.post('/v1/circles/rotations/${Uri.encodeComponent(rotationId)}/cancel', const {});

  /// Organiser only: nudges members who have not agreed (before the start) or not paid this
  /// round. Allowed once a day. Returns `{reminded, nextAllowedAt}`.
  Future<Map<String, dynamic>> remindRotation(String rotationId) =>
      _api.post('/v1/circles/rotations/${Uri.encodeComponent(rotationId)}/remind', const {});

  /// Pays this round's contribution into the pot. The response's `payout` is set when this
  /// payment completed the round and the pot went to the member whose turn it is.
  Future<Map<String, dynamic>> payRotation(String rotationId, {required String pin, required String idempotencyKey}) =>
      _api.post('/v1/circles/rotations/${Uri.encodeComponent(rotationId)}/pay', {'pin': pin},
          headers: {'Idempotency-Key': idempotencyKey});
}
