import '../core/format.dart';
import 'models.dart';

/// A payment the wallet cannot cover only ends in a failed transaction, so every screen that
/// spends from the wallet checks the amount against the balance before it goes any further.
/// Amounts are compared in exact minor units, never as doubles.

/// "245000.00" or "5000" → minor units; null when it isn't a plain decimal amount.
BigInt? minorUnits(String? decimal) {
  final cleaned = (decimal ?? '').trim().replaceAll(',', '');
  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
  if (match == null) return null;
  return BigInt.parse(match.group(1)!) * BigInt.from(100) + BigInt.parse((match.group(2) ?? '').padRight(2, '0'));
}

/// Minor units → a plain decimal string ("150050" → "1500.50").
String decimalOf(BigInt minor) {
  final digits = minor.toString().padLeft(3, '0');
  return '${digits.substring(0, digits.length - 2)}.${digits.substring(digits.length - 2)}';
}

/// True when [wallet] holds at least [amount] (a decimal string). An unknown balance or amount
/// is not treated as short: the server still refuses what the wallet can't pay.
bool walletCovers(WalletSummary? wallet, String? amount) {
  final have = minorUnits(wallet?.balance);
  final need = minorUnits(amount);
  if (have == null || need == null) return true;
  return have >= need;
}

/// The message shown when [amount] is more than the wallet holds; null when it is covered.
String? shortfallMessage(WalletSummary? wallet, String? amount, {bool includingFee = false}) {
  if (wallet == null || walletCovers(wallet, amount)) return null;
  final need = formatMoney(amount!, wallet.currency);
  final have = formatMoney(wallet.balance, wallet.currency);
  return 'Not enough balance. You have $have and this needs $need${includingFee ? ' including the fee' : ''}. '
      'Add money or enter a smaller amount.';
}
