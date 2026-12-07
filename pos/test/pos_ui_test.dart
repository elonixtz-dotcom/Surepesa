import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa_pos/main.dart';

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
  final button = find.text('Activate demo terminal');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('cashier can enter amount and open a simulated QR in one tap', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SurePesaPos());
    await activate(tester);
    for (final digit in ['2','5','0','0']) {
      final target = find.text(digit);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }
    expect(find.text('TZS 2,500'), findsOneWidget);
    await tester.ensureVisible(find.text('Scan to pay'));
    await tester.tap(find.text('Scan to pay'));
    // Pump navigation without waiting for the intentionally continuous status spinner.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.text('Awaiting authorization'), findsOneWidget);
    expect(find.text('DEMO QR — NOT PAYABLE'), findsOneWidget);
    await tester.ensureVisible(find.text('Simulate approval'));
    await tester.tap(find.text('Simulate approval'));
    await tester.pumpAndSettle();
    expect(find.text('Simulated payment successful'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact terminal uses PIN only and rejects an incorrect unlock', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SurePesaPos());
    expect(find.byType(TextField), findsNothing);
    await activate(tester);
    await tester.tap(find.byTooltip('Lock terminal'));
    await tester.pumpAndSettle();
    await enterPin(tester, '000000');
    await tester.ensureVisible(find.text('Unlock terminal'));
    await tester.tap(find.text('Unlock terminal'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect demo PIN. Try again.'), findsOneWidget);
    await enterPin(tester, '246810');
    await tester.ensureVisible(find.text('Unlock terminal'));
    await tester.tap(find.text('Unlock terminal'));
    await tester.pumpAndSettle();
    expect(find.text('How will they pay?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
