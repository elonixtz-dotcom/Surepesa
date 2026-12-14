import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/workspace.dart';
import 'package:surepesa/operations/workspace_insights.dart';
import 'package:surepesa/widgets/privacy_cover.dart';
import 'package:surepesa/core/theme.dart';

void main(){
  testWidgets('close cover removes balances and chart, and reveal restores the same amounts', (tester)async{
    tester.view.physicalSize=const Size(390,844);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:buildTheme(),home:const OperationsWorkspace(
      workspace:WorkspaceType.both,initialAgencyAccounts:{'WK-01','WK-03'},initialBusinessAccounts:{'BZ-01'})));
    expect(find.text('TZS 1,570,000'),findsOneWidget);
    expect(find.text('TZS 950,000'),findsOneWidget);
    expect(find.byType(FloatDistributionBar),findsOneWidget);
    await tester.tap(find.byTooltip('Hide financial details'));
    await tester.pump();
    expect(find.text('TZS 1,570,000'),findsNothing);
    expect(find.text('TZS 950,000'),findsNothing);
    expect(find.text('TZS 1,200,000'),findsNothing);
    expect(find.byType(FloatDistributionBar),findsNothing);
    expect(find.byType(PrivateBalanceCover),findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(find.text('Financial details hidden'),findsOneWidget);
    expect(find.text('Transaction chart hidden'),findsOneWidget);
    expect(find.text('TZS 1,200,000'),findsNothing);
    await tester.tap(find.text('Accounts'));
    await tester.pumpAndSettle();
    expect(find.text('Agency line •4521'),findsNothing);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Business'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivateBalanceCover),findsOneWidget);
    await tester.tap(find.text('Wakala').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show financial details'));
    await tester.pumpAndSettle();
    expect(find.text('TZS 1,570,000'),findsOneWidget);
    expect(find.text('TZS 950,000'),findsOneWidget);
    expect(find.byType(FloatDistributionBar),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
