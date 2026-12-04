import '../state/circle_models.dart';
import 'api_client.dart';

/// Circles ★ endpoints (/v1/circles). Tracking goals only record contributions; funded goals
/// (MVP V2) hold money in the goal's own wallet and release it under the agreed policy.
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

  Future<void> leave(String id) => _api.post('/v1/circles/${Uri.encodeComponent(id)}/leave', const {});

  Future<void> setMemberRole(String id, String userId, String role) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}/role', {'role': role});

  Future<void> removeMember(String id, String userId) =>
      _api.post('/v1/circles/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}/remove', const {});

  Future<void> archive(String id) =>
      _api.patch('/v1/circles/${Uri.encodeComponent(id)}', {'archive': true}).then((_) {});

  // ─────────────── funded goals ───────────────

  Future<void> createFundedGoal(
    String circleId, {
    required String title,
    required String targetAmountMinor,
    required String releasePolicy,
    String? dueDate,
    String? expectedPerMemberMinor,
    String? frequency,
    List<String>? approverUserIds,
  }) =>
      _api.post('/v1/circles/${Uri.encodeComponent(circleId)}/funded-goals', {
        'title': title,
        'targetAmount': targetAmountMinor,
        'releasePolicy': releasePolicy,
        if (dueDate != null) 'dueDate': dueDate,
        if (expectedPerMemberMinor != null) 'expectedPerMember': expectedPerMemberMinor,
        if (frequency != null) 'frequency': frequency,
        if (approverUserIds != null && approverUserIds.isNotEmpty) 'approverUserIds': approverUserIds,
      });

  Future<GoalFunding> funding(String goalId) async =>
      GoalFunding.fromJson(await _api.get('/v1/circles/goals/${Uri.encodeComponent(goalId)}/funding'));

  Future<void> acceptPolicy(String goalId) =>
      _api.post('/v1/circles/goals/${Uri.encodeComponent(goalId)}/accept-policy', const {});

  /// Moves money from the member's wallet into the goal wallet. Returns the transaction status.
  Future<String> contributeFunded(String goalId, {required String amountMinor, required String pin, required String idempotencyKey}) async {
    final data = await _api.post(
      '/v1/circles/goals/${Uri.encodeComponent(goalId)}/contribute',
      {'amount': amountMinor, 'pin': pin},
      headers: {'Idempotency-Key': idempotencyKey},
      acceptStatuses: const {422},
    );
    if (data['status'] != 'SUCCESS') {
      throw ApiException(422, 'CONTRIBUTION_FAILED', data['failureReason'] as String? ?? 'The contribution did not go through');
    }
    return data['status'] as String;
  }

  Future<CircleWithdrawalView> requestWithdrawal(
    String goalId, {
    required String amountMinor,
    required String destination,
    String? merchantCode,
    String? reason,
  }) async =>
      CircleWithdrawalView.fromJson(await _api.post('/v1/circles/goals/${Uri.encodeComponent(goalId)}/withdrawals', {
        'amount': amountMinor,
        'destination': destination,
        if (merchantCode != null && merchantCode.isNotEmpty) 'merchantCode': merchantCode,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      }));

  Future<CircleWithdrawalView> voteWithdrawal(String withdrawalId, {required bool approve}) async => CircleWithdrawalView.fromJson(
      await _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(withdrawalId)}/${approve ? 'approve' : 'reject'}', const {}));

  Future<CircleWithdrawalView> executeWithdrawal(String withdrawalId, String pin) async => CircleWithdrawalView.fromJson(
      await _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(withdrawalId)}/execute', {'pin': pin}));

  Future<CircleWithdrawalView> cancelWithdrawal(String withdrawalId) async => CircleWithdrawalView.fromJson(
      await _api.post('/v1/circles/withdrawals/${Uri.encodeComponent(withdrawalId)}/cancel', const {}));
}
