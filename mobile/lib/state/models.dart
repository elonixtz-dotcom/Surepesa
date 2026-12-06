import '../core/config.dart';

class WalletSummary {
  WalletSummary({
    required this.id,
    required this.currency,
    required this.balance,
    required this.status,
  });

  factory WalletSummary.fromJson(Map<String, dynamic> j) => WalletSummary(
        id: j['id'] as String,
        currency: j['currency'] as String,
        balance: j['balance'] as String,
        status: j['status'] as String,
      );

  final String id;
  final String currency;

  /// Decimal string from the API, e.g. "245000.00". Never parsed into a double.
  final String balance;
  final String status;
}

/// Optional modules the API serves (its FEATURE_* switches). The app shows exactly these.
class AppFeatures {
  const AppFeatures({this.cards = false, this.escrow = false, this.borderless = false});

  /// Used until /v1/me answers, and with an API that does not report features yet.
  static const fallback = AppFeatures(
    cards: AppConfig.cardsEnabled,
    escrow: AppConfig.escrowEnabled,
    borderless: AppConfig.borderlessEnabled,
  );

  factory AppFeatures.fromJson(Map<String, dynamic>? j) => j == null
      ? fallback
      : AppFeatures(
          cards: j['cards'] as bool? ?? false,
          escrow: j['escrow'] as bool? ?? false,
          borderless: j['borderless'] as bool? ?? false,
        );

  final bool cards;
  final bool escrow;
  final bool borderless;
}

class Me {
  Me({
    required this.id,
    required this.email,
    required this.phoneNumber,
    required this.status,
    required this.kycStatus,
    this.kycTier = 'TIER_0',
    required this.hasPin,
    required this.firstName,
    required this.lastName,
    required this.wallets,
    this.features = AppFeatures.fallback,
  });

  factory Me.fromJson(Map<String, dynamic> j) {
    final profile = j['profile'] as Map<String, dynamic>?;
    return Me(
      id: j['id'] as String,
      email: j['email'] as String?,
      phoneNumber: j['phoneNumber'] as String?,
      status: j['status'] as String,
      kycStatus: j['kycStatus'] as String,
      kycTier: j['kycTier'] as String? ?? 'TIER_0',
      hasPin: j['hasPin'] as bool? ?? false,
      firstName: profile?['firstName'] as String?,
      lastName: profile?['lastName'] as String?,
      wallets: (j['wallets'] as List<dynamic>)
          .map((w) => WalletSummary.fromJson(w as Map<String, dynamic>))
          .toList(),
      features: AppFeatures.fromJson(j['features'] as Map<String, dynamic>?),
    );
  }

  final String id;
  final String? email;
  final String? phoneNumber;
  final String status;
  final String kycStatus;

  /// TIER_0 (unverified), TIER_1 (ID checked), TIER_2 (NIDA + selfie): sets send limits.
  final String kycTier;

  /// Whether a transaction PIN is set. Payments out of the wallet need one.
  final bool hasPin;
  final String? firstName;
  final String? lastName;
  final List<WalletSummary> wallets;
  final AppFeatures features;

  bool get needsOnboarding => phoneNumber == null || firstName == null;
  bool get isVerified => kycStatus == 'APPROVED';
  String get displayName => [firstName, lastName].whereType<String>().join(' ');

  WalletSummary? walletIn(String currency) {
    for (final w in wallets) {
      if (w.currency == currency) return w;
    }
    return null;
  }
}
