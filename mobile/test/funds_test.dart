import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/state/funds.dart';
import 'package:surepesa/state/models.dart';

WalletSummary wallet(String balance) => WalletSummary(id: 'w1', currency: 'TZS', balance: balance, status: 'ACTIVE');

void main() {
  test('reads decimal amounts exactly', () {
    expect(minorUnits('5000'), BigInt.from(500000));
    expect(minorUnits('1,500.5'), BigInt.from(150050));
    expect(minorUnits('abc'), isNull);
    expect(decimalOf(BigInt.from(150050)), '1500.50');
    expect(decimalOf(BigInt.from(7)), '0.07');
  });

  test('allows the exact balance and anything below it', () {
    expect(walletCovers(wallet('10000.00'), '10000'), isTrue);
    expect(walletCovers(wallet('10000.00'), '9999.99'), isTrue);
    expect(shortfallMessage(wallet('10000.00'), '10000'), isNull);
  });

  test('refuses an amount above the balance, even by one cent', () {
    expect(walletCovers(wallet('10000.00'), '10000.01'), isFalse);
    final message = shortfallMessage(wallet('10000.00'), '25000', includingFee: true)!;
    expect(message, contains('Not enough balance'));
    expect(message, contains('including the fee'));
  });
}
