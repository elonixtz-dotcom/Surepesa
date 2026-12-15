enum CommissionSource { imported, currentSession }

/// A commission observation in the local simulation. A null amount means the
/// provider response did not include commission information.
class CommissionRecord {
  const CommissionRecord({
    required this.source,
    required this.outletId,
    required this.accountId,
    required this.provider,
    required this.reference,
    required this.amountTzs,
  });

  final CommissionSource source;
  final String outletId, accountId, provider, reference;
  final int? amountTzs;

  (CommissionSource, String, String, String) get _identity =>
      (source, outletId, accountId, reference);
}

class CommissionSummary {
  const CommissionSummary._(
    this.totalTzs,
    this.reportedCount,
    this.missingCount,
  );

  final int? totalTzs;
  final int reportedCount, missingCount;

  static CommissionSummary _for(
    Iterable<CommissionRecord> records,
    CommissionSource source,
  ) {
    var total = 0;
    var reported = 0;
    var missing = 0;
    for (final record in records.where((record) => record.source == source)) {
      final amount = record.amountTzs;
      if (amount == null) {
        missing++;
      } else {
        total += amount;
        reported++;
      }
    }
    return CommissionSummary._(reported == 0 ? null : total, reported, missing);
  }
}

/// Read-only report. The same transaction can have the same reference as one
/// in another account or outlet. Imported references have their own scope.
class CommissionReport {
  factory CommissionReport(Iterable<CommissionRecord> records) {
    final unique =
        <(CommissionSource, String, String, String), CommissionRecord>{};
    for (final record in records) {
      unique.putIfAbsent(record._identity, () => record);
    }
    return CommissionReport._(List.unmodifiable(unique.values));
  }

  const CommissionReport._(this.records);

  final List<CommissionRecord> records;

  CommissionSummary get imported =>
      CommissionSummary._for(records, CommissionSource.imported);
  CommissionSummary get currentSession =>
      CommissionSummary._for(records, CommissionSource.currentSession);

  Map<String, CommissionReport> get byProvider => _groupBy((r) => r.provider);
  Map<String, CommissionReport> get byAccount => _groupBy((r) => r.accountId);
  Map<String, CommissionReport> get byOutlet => _groupBy((r) => r.outletId);

  Map<String, CommissionReport> _groupBy(
    String Function(CommissionRecord) key,
  ) {
    final groups = <String, List<CommissionRecord>>{};
    for (final record in records) {
      groups.putIfAbsent(key(record), () => []).add(record);
    }
    return Map.unmodifiable({
      for (final group in groups.entries)
        group.key: CommissionReport._(List.unmodifiable(group.value)),
    });
  }
}
