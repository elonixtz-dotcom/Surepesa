import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';

void main(){
  test('customer receipt reference is synthetic and tied to original instruction',(){
    final scope=OperationsPreview();
    const key='quick-service-test-0001';
    final e=scope.start(Service.electricity,'WK-01',50000,'SAMPLE-METER-01',customerRef:'SAMPLE-CUSTOMER-01',requestKey:key);
    expect(e.customerRef,'SAMPLE-CUSTOMER-01');
    expect(identical(e,scope.start(Service.electricity,'WK-01',50000,'SAMPLE-METER-01',customerRef:'SAMPLE-CUSTOMER-01',requestKey:key)),true);
    expect(()=>scope.start(Service.electricity,'WK-01',50000,'SAMPLE-METER-01',customerRef:'SAMPLE-CUSTOMER-02',requestKey:key),throwsStateError);
    scope.resolve(e,true);
    expect(e.status,PreviewStatus.completed);
    expect(scope.entries.length,1);
    expect(()=>scope.start(Service.cashIn,'WK-01',50000,'SAMPLE-001',customerRef:'0712345678'),throwsStateError);
  });
  test('provider activity remains account specific and cash-out still requires handover',(){
    final scope=OperationsPreview();
    final e=scope.start(Service.cashOut,'WK-03',50000,'SAMPLE-CUSTOMER-02',customerRef:'SAMPLE-CUSTOMER-02');
    scope.resolve(e,true);
    expect(e.status,PreviewStatus.confirmed);
    expect(scope.cash,1200000);
    expect(scope.entries.where((r)=>r.accountId=='WK-01'),isEmpty);
    expect(scope.entries.where((r)=>r.accountId=='WK-03').single,e);
    scope.recordCash(e);
    expect(scope.cash,1150000);
    expect(e.status,PreviewStatus.completed);
  });
}
