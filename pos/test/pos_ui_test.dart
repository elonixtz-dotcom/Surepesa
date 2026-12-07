import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa_pos/main.dart';

void setTerminalSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.tap(target);
}

Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    final key = find.byKey(ValueKey('pin-$digit'));
    await tester.ensureVisible(key);
    await tester.tap(key);
    await tester.pump();
  }
}

Future<void> activate(WidgetTester tester) async {
  await enterPin(tester, '246810');
  await tapText(tester, 'Activate terminal');
  await tester.pumpAndSettle();
}

Future<void> amount(WidgetTester tester, String value) async {
  for (final digit in value.split('')) {
    await tapText(tester, digit);
    await tester.pump();
  }
  await tapText(tester, 'Continue');
  await tester.pumpAndSettle();
}

Future<void> waitForAuthorization(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
  expect(find.text('Awaiting authorization'), findsOneWidget);
}

void main() {
  testWidgets('guided QR flow preserves explicit test safeguards', (tester) async {
    setTerminalSize(tester, const Size(390, 844));
    await tester.pumpWidget(const SurePesaPos());
    await activate(tester);
    expect(find.text('Scan to pay'), findsNothing);
    await amount(tester, '2500');
    expect(find.text('Payment methods'), findsOneWidget);
    expect(find.text('TZS 2,500'), findsOneWidget);
    await tapText(tester, 'Scan to pay');
    await tester.pump();
    expect(find.text('Preparing payment'), findsOneWidget);
    await waitForAuthorization(tester);
    expect(find.text('TEST QR · NOT PAYABLE'), findsOneWidget);
    await tapText(tester, 'Simulate approval');
    await tester.pumpAndSettle();
    expect(find.text('Payment complete'), findsOneWidget);
    expect(find.text('Test transaction · No real funds moved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact terminal requires PIN and rejects incorrect unlock', (tester) async {
    setTerminalSize(tester, const Size(320, 640));
    await tester.pumpWidget(const SurePesaPos());
    expect(find.byType(TextField), findsNothing);
    await activate(tester);
    await tester.tap(find.byTooltip('Lock terminal'));
    await tester.pumpAndSettle();
    await enterPin(tester, '000000');
    await tapText(tester, 'Unlock terminal');
    await tester.pumpAndSettle();
    expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
    await enterPin(tester, '246810');
    await tapText(tester, 'Unlock terminal');
    await tester.pumpAndSettle();
    expect(find.text('Amount to collect'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile money separates provider and phone steps', (tester) async {
    setTerminalSize(tester, const Size(390, 844));
    await tester.pumpWidget(const SurePesaPos());
    await activate(tester);
    await amount(tester, '1200');
    await tapText(tester, 'Mobile money');
    await tester.pumpAndSettle();
    expect(find.text('Mobile network'), findsOneWidget);
    for (final name in ['M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa']) {
      expect(find.byKey(ValueKey('provider-$name')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('provider-M-Pesa')));
    await tester.pumpAndSettle();
    expect(find.text('Customer number'), findsOneWidget);
    await tapText(tester, 'Continue');
    await waitForAuthorization(tester);
    expect(find.text('M-Pesa · USSD push'), findsOneWidget);
    await tapText(tester, 'Keep pending · Next customer');
    await tester.pumpAndSettle();
    expect(find.text('1 pending payments'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider selection can go back without creating a payment', (tester) async {
    setTerminalSize(tester, const Size(390, 844));
    await tester.pumpWidget(const SurePesaPos());
    await activate(tester);
    await amount(tester, '3000');
    await tapText(tester, 'Card');
    await tester.pumpAndSettle();
    expect(find.text('Card network'), findsOneWidget);
    for (final name in ['Visa', 'Mastercard', 'UnionPay']) {
      expect(find.byKey(ValueKey('provider-$name')), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Payment methods'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('TZS 3,000'), findsOneWidget);
    expect(find.textContaining('pending payments'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
