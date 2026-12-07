import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa_pos/main.dart';

void main() {
  testWidgets('cashier can enter amount and start a simulated QR', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const SurePesaPos());
    await tester.ensureVisible(find.text('Activate demo terminal'));
    await tester.tap(find.text('Activate demo terminal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.tap(find.text('5'));
    await tester.tap(find.text('0'));
    await tester.tap(find.text('0'));
    await tester.pumpAndSettle();
    expect(find.text('TZS 2,500'), findsOneWidget);
    await tester.ensureVisible(find.text('Scan to pay'));
    await tester.tap(find.text('Scan to pay'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate demo QR'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Awaiting authorization'), findsOneWidget);
    expect(find.text('DEMO QR — NOT PAYABLE'), findsOneWidget);
    await tester.ensureVisible(find.text('Simulate approval'));
    await tester.tap(find.text('Simulate approval'));
    await tester.pumpAndSettle();
    expect(find.text('Simulated payment successful'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
