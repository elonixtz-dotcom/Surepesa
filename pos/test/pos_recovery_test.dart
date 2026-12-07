import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surepesa_pos/main.dart';
import 'package:surepesa_pos/pos_design.dart';
import 'package:surepesa_pos/pos_api.dart';
import 'package:surepesa_pos/pos_engine.dart';

const rememberedTerminal = {
  'id': 'remembered-device',
  'label': 'Test till',
  'businessId': 'remembered-business',
  'businessName': 'Remembered test merchant',
  'outletId': 'remembered-outlet',
  'outletName': 'Main test outlet',
};

http.Response response(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

class RecoveryHarness {
  RecoveryHarness(FutureOr<http.Response> Function(http.Request) handler) {
    store.value = {
      'deviceToken': 'remembered-test-credential',
      'terminal': rememberedTerminal,
    };
    engine = PosEngine(
      api: PosApi(
        baseUrl: 'https://test.invalid',
        client: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
      ),
      store: store,
    );
  }

  final store = MemoryEnrollmentStore();
  final requests = <http.Request>[];
  late final PosEngine engine;

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await engine.initialize();
    await tester.pumpWidget(SurePesaPos(engine: engine));
    await tester.pumpAndSettle();
  }
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
}

Future<void> openRecovery(WidgetTester tester) async {
  await tapLabel(tester, 'Forgot PIN?');
  await tester.pumpAndSettle();
  expect(find.text('Reconnect this terminal'), findsOneWidget);
}

Future<void> openNewTerminal(WidgetTester tester) async {
  await tapLabel(tester, 'Connect another terminal');
  await tester.pumpAndSettle();
  expect(
    find.descendant(
      of: find.byType(ConnectTerminalSheet),
      matching: find.text('Connect another terminal'),
    ),
    findsOneWidget,
  );
}

Future<void> fillRecovery(WidgetTester tester,
    {String confirmation = '258369'}) async {
  final fields = find.byType(TextField);
  for (final item in [(0, 'TESTCODE1234'), (1, '258369'), (2, confirmation)]) {
    await tester.ensureVisible(fields.at(item.$1));
    await tester.enterText(fields.at(item.$1), item.$2);
  }
  tester.testTextInput.hide();
  await tester.pump();
}

List<TextEditingController> controllers(WidgetTester tester) => tester
    .widgetList<TextField>(find.byType(TextField))
    .map((field) => field.controller!)
    .toList();

void main() {
  ambientMotion =
      false; // endless background loops would never let tests settle
  testWidgets(
      'paired locked recovery can be closed without losing enrollment and clears outgoing fields',
      (tester) async {
    final harness =
        RecoveryHarness((_) => throw StateError('No API call expected'));
    await harness.show(tester);
    final before = jsonEncode(harness.store.value);
    expect(harness.engine.active, isFalse);
    expect(harness.engine.paired, isTrue);
    await openRecovery(tester);
    expect(
        find.textContaining('choose Reconnect on this device'), findsOneWidget);
    expect(find.textContaining('Use the code for this same device'),
        findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).obscureText,
        isTrue);
    expect(tester.widget<TextField>(find.byType(TextField).at(2)).obscureText,
        isTrue);
    await fillRecovery(tester);
    final outgoing = controllers(tester);
    await tester.ensureVisible(find.byTooltip('Close'));
    await tester.tap(find.byTooltip('Close'));
    expect(
        outgoing.map((controller) => controller.text), everyElement(isEmpty));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectTerminalSheet), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(harness.engine.active, isFalse);
    expect(harness.engine.paired, isTrue);
    expect(jsonEncode(harness.store.value), before);
    expect(harness.requests, isEmpty);

    // Back dismissal must clear fields as well as the explicit Close button.
    await openRecovery(tester);
    expect(controllers(tester).map((controller) => controller.text),
        everyElement(isEmpty));
    await fillRecovery(tester);
    final dismissed = controllers(tester);
    await tester.binding.handlePopRoute();
    expect(
        dismissed.map((controller) => controller.text), everyElement(isEmpty));
    await tester.pumpAndSettle();
    expect(harness.engine.active, isFalse);
    expect(jsonEncode(harness.store.value), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('invalid recovery code never unlocks or replaces enrollment',
      (tester) async {
    final reply = Completer<http.Response>();
    final harness = RecoveryHarness((request) {
      expect(request.url.path, '/v1/pos/pair');
      return reply.future;
    });
    await harness.show(tester);
    final before = jsonEncode(harness.store.value);
    await openRecovery(tester);
    await fillRecovery(tester, confirmation: '258368');
    await tapLabel(tester, 'Reconnect terminal');
    await tester.pumpAndSettle();
    expect(find.text('The PINs do not match.'), findsOneWidget);
    expect(harness.requests, isEmpty);
    await fillRecovery(tester);
    await tapLabel(tester, 'Reconnect terminal');
    await tester.pump();
    expect(harness.engine.active, isFalse);
    expect(jsonEncode(harness.store.value), before);
    expect(harness.requests, hasLength(1));
    expect(jsonDecode(harness.requests.single.body),
        {'code': 'TESTCODE1234', 'pin': '258369'});
    expect(
        harness.requests.single.headers.containsKey('authorization'), isFalse);
    await tester.flingFrom(
      tester.getTopLeft(find.byType(BottomSheet)) + const Offset(160, 6),
      const Offset(0, 450),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ConnectTerminalSheet), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(ConnectTerminalSheet), findsOneWidget);
    reply.complete(response({
      'error': {
        'code': 'INVALID_PAIRING_CODE',
        'message': 'This pairing code is invalid, expired or already used.',
      },
    }, 400));
    await tester.pumpAndSettle();
    expect(find.text('This pairing code is invalid, expired or already used.'),
        findsOneWidget);
    expect(harness.engine.active, isFalse);
    expect(harness.engine.paired, isTrue);
    expect(jsonEncode(harness.store.value), before);
    await tester.ensureVisible(find.byTooltip('Close'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'connecting another terminal preserves enrollment until authorized success',
      (tester) async {
    const replacementTerminal = {
      'id': 'replacement-device',
      'label': 'Replacement test terminal',
      'businessId': 'replacement-business',
      'businessName': 'Replacement test merchant',
      'outletId': 'replacement-outlet',
      'outletName': 'Replacement test outlet',
    };
    final reply = Completer<http.Response>();
    final harness = RecoveryHarness((request) {
      if (request.url.path.endsWith('/pair')) return reply.future;
      expect(request.url.path, '/v1/pos/payments');
      return response({'items': []});
    });
    await harness.show(tester);
    final before = jsonEncode(harness.store.value);
    await openNewTerminal(tester);
    expect(find.textContaining('saved terminal’s PIN is not required'),
        findsOneWidget);
    expect(find.text('New six-digit terminal PIN'), findsNothing);
    await fillRecovery(tester);
    final cancelled = controllers(tester);
    await tester.ensureVisible(find.byTooltip('Close'));
    await tester.tap(find.byTooltip('Close'));
    expect(
        cancelled.map((controller) => controller.text), everyElement(isEmpty));
    await tester.pumpAndSettle();
    expect(harness.engine.active, isFalse);
    expect(jsonEncode(harness.store.value), before);
    expect(harness.requests, isEmpty);

    await openNewTerminal(tester);
    await fillRecovery(tester);
    final outgoing = controllers(tester);
    await tapLabel(tester, 'Connect terminal');
    await tester.pump();
    expect(harness.engine.active, isFalse);
    expect(jsonEncode(harness.store.value), before);
    reply.complete(response({
      'deviceToken': 'replacement-test-credential',
      'sessionToken': 'replacement-test-session',
      'sessionExpiresAt':
          DateTime.now().add(const Duration(hours: 8)).toIso8601String(),
      'terminal': replacementTerminal,
      'sandbox': true,
    }));
    await tester.pumpAndSettle();
    expect(harness.engine.active, isTrue);
    expect(harness.engine.terminalLabel, 'Replacement test terminal');
    expect(harness.engine.businessName, 'Replacement test merchant');
    expect(harness.engine.outletName, 'Replacement test outlet');
    expect(harness.store.value!['deviceToken'], 'replacement-test-credential');
    expect(harness.store.value!['terminal'], replacementTerminal);
    expect(harness.store.value!.keys,
        unorderedEquals(['deviceToken', 'terminal']));
    expect(jsonEncode(harness.store.value), isNot(contains('258369')));
    expect(
        outgoing.map((controller) => controller.text), everyElement(isEmpty));
    expect(find.byType(ConnectTerminalSheet), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Amount to collect'), findsOneWidget);
    expect(find.text('REPLACEMENT TEST TERMINAL'), findsOneWidget);
    expect(find.text('Replacement test outlet'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('connection actions wait for the existing PIN unlock request',
      (tester) async {
    final reply = Completer<http.Response>();
    final harness = RecoveryHarness((request) {
      expect(request.url.path, '/v1/pos/unlock');
      return reply.future;
    });
    await harness.show(tester);
    for (final digit in '258369'.split('')) {
      final target = find.byKey(ValueKey('pin-$digit'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }
    await tapLabel(tester, 'Unlock terminal');
    await tester.pump();
    final recovery = find.widgetWithText(TextButton, 'Forgot PIN?');
    final newTerminal =
        find.widgetWithText(OutlinedButton, 'Connect another terminal');
    expect(tester.widget<TextButton>(recovery).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(newTerminal).onPressed, isNull);
    expect(find.byType(ConnectTerminalSheet), findsNothing);
    reply.complete(response({
      'error': {'code': 'WRONG_PIN', 'message': 'Incorrect PIN.'},
    }, 403));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(recovery).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(newTerminal).onPressed, isNotNull);
    expect(harness.engine.active, isFalse);
    expect(harness.engine.paired, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
