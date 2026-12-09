import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/core/theme.dart';
import 'package:surepesa/screens/device_blocked_screen.dart';
import 'package:surepesa/services/device_integrity.dart';

void main() {
  test('maps the native status to the risks that block the app', () {
    expect(DeviceIntegrity.fromStatus(const {}), isEmpty);
    expect(DeviceIntegrity.fromStatus(const {'developerOptions': false, 'usbDebugging': false}), isEmpty);
    expect(
      DeviceIntegrity.fromStatus(const {'developerOptions': true, 'usbDebugging': true}),
      [DeviceRisk.developerOptions, DeviceRisk.usbDebugging],
    );
    expect(DeviceIntegrity.fromStatus(const {'jailbroken': true}), [DeviceRisk.jailbroken]);
    expect(DeviceIntegrity.fromStatus(const {'debuggerAttached': true}), [DeviceRisk.debuggerAttached]);
  });

  test('debug test runs do not enforce the check (developers keep Developer options on)', () {
    expect(DeviceIntegrity.enforced, isFalse);
  });

  testWidgets('the block screen names the problem and offers the fix', (tester) async {
    var checks = 0;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // flutter test runs as Android by default.
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: DeviceBlockedScreen(
        risks: const [DeviceRisk.developerOptions, DeviceRisk.usbDebugging],
        onCheckAgain: () => checks++,
      ),
    ));
    expect(find.text('Developer options is turned on'), findsOneWidget);
    expect(find.text('USB debugging is turned on'), findsOneWidget);
    expect(find.text('Open Developer options'), findsOneWidget);
    final again = find.text('I’ve fixed it, check again');
    await tester.ensureVisible(again);
    await tester.pumpAndSettle();
    await tester.tap(again);
    expect(checks, 1);
  });

  testWidgets('a jailbroken iPhone gets no settings button, only the explanation', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: DeviceBlockedScreen(risks: const [DeviceRisk.jailbroken], onCheckAgain: () {}),
    ));
    expect(find.text('This iPhone appears to be jailbroken'), findsOneWidget);
    expect(find.textContaining('Open'), findsNothing);
  });
}
