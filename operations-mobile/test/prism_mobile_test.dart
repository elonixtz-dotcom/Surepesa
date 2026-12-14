import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/connectivity.dart';
import 'package:surepesa/operations/provider_connection_ui.dart';
import 'package:surepesa/operations/workspace_insights.dart';

void main(){
  test('float distribution includes connected accounts only and updates after transactions',(){
    final scope=OperationsPreview();
    for(final a in scope.accounts){a.connected=a.id=='WK-01'||a.id=='WK-03';}
    final slices=floatSlices(scope);
    expect(slices.length,2);
    expect(slices.first.total,1570000);
    expect(slices.fold<double>(0,(n,s)=>n+s.fraction),closeTo(1,0.00001));
    final e=scope.start(Service.cashIn,'WK-01',50000,'SAMPLE-IN');
    expect(activityCounts(scope.entries)[PreviewStatus.pending],1);
    scope.resolve(e,true);
    expect(floatSlices(scope).first.total,1520000);
    expect(activityCounts(scope.entries)[PreviewStatus.completed],1);
    for(final a in scope.accounts){a.connected=false;}
    expect(floatSlices(scope),isEmpty);
    expect(floatSlices(OperationsPreview(wakala:false)),isEmpty);
  });
  testWidgets('provider journey completes only after explicit authorization', (tester)async{
    tester.view.physicalSize=const Size(390,844);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope=OperationsPreview();
    var connected=false;
    await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>Scaffold(body:TextButton(
      onPressed:()async{
        final result=await showSampleProviderConnection(context,fixture:scope.providerFixture(scope.account('WK-01')),
          channel:()=>TransactionChannel.data);
        connected=result!=null;
      },child:const Text('Start'))))));
    await tester.tap(find.text('Start'));await tester.pumpAndSettle();
    expect(find.text('Connect your account'),findsOneWidget);
    expect(connected,false);
    await tester.tap(find.text('Authorize test account'));
    await tester.pump();await tester.pump(const Duration(milliseconds:1100));
    await tester.pump(const Duration(milliseconds:1300));await tester.pumpAndSettle();
    expect(find.text('You’re connected'),findsOneWidget);
    expect(connected,false);
    await tester.tap(find.text('Open workspace'));await tester.pumpAndSettle();
    expect(connected,true);
    expect(tester.takeException(),isNull);
  });
}
