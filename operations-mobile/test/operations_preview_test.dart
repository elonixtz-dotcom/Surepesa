import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';

void main(){
  test('withdrawal needs provider confirmation and handover only once',(){
    final s=OperationsPreview();
    final e=s.start(Service.cashOut,'WK-01',50000,'TEST');
    s.recordCash(e);expect(s.cash,1200000);
    s.resolve(e,true);s.resolve(e,true);
    expect(s.account('WK-01').balance,1000000);
    expect(s.cash,1200000);
    s.recordCash(e);s.recordCash(e);expect(s.cash,1150000);
  });
  test('insufficient cash and float rejected',(){
    final s=OperationsPreview();
    expect(()=>s.start(Service.cashIn,'WK-02',100000,'TEST'),throwsStateError);
    expect(()=>s.start(Service.cashOut,'WK-01',1300000,'TEST'),throwsStateError);
  });
  test('failed operation changes no float or cash',(){
    final s=OperationsPreview();
    final e=s.start(Service.bill,'WK-01',20000,'TEST');
    s.resolve(e,false);
    expect(s.cash,1200000);expect(s.account('WK-01').balance,950000);
  });
  test('float replenishment uses separate finite reserve',(){
    final s=OperationsPreview();
    final e=s.start(Service.refill,'WK-02',420000,'TEST',payerMethod:'Sample super-agent');
    s.resolve(e,true);s.resolve(e,true);
    expect(s.account('WK-02').balance,500000);expect(s.refillReserve,580000);
  });
  test('business checkout requires payer method and explicit provider response',(){
    final s=OperationsPreview(wakala:false);
    final e=s.start(Service.link,'BZ-04',85000,'TEST');
    s.resolve(e,true);expect(s.collected,0);
    s.beginCheckout(e,'M-Pesa');expect(e.provider,'CRDB');expect(e.payerMethod,'M-Pesa');
    s.resolve(e,true);s.resolve(e,true);
    expect(s.collected,85000);expect(s.account('BZ-04').balance,0);
  });
  test('business can create concurrent requests but cannot operate agency float',(){
    final s=OperationsPreview(wakala:false);
    s.start(Service.link,'BZ-01',1000,'ONE');s.start(Service.link,'BZ-02',2000,'TWO');
    expect(s.pendingCount,2);
    expect(()=>s.start(Service.cashIn,'BZ-01',50000,'THREE'),throwsStateError);
  });
  test('agency and business scopes are separate',(){
    final a=OperationsPreview(),b=OperationsPreview(wakala:false);
    final e=b.start(Service.pushBill,'BZ-01',85000,'TEST',payerMethod:'M-Pesa');
    b.resolve(e,true);
    expect(b.collected,85000);expect(a.collected,0);expect(a.account('WK-01').balance,950000);
    expect(()=>a.start(Service.link,'WK-01',1000,'TEST'),throwsStateError);
  });
  test('external provider reference cannot be counted twice',(){
    final s=OperationsPreview(wakala:false);
    expect(s.recordExternalSample('BZ-05',320000,'SEL-ONE'),true);
    expect(s.recordExternalSample('BZ-05',320000,'SEL-ONE'),false);
    expect(s.collected,320000);
  });
  test('multiple accounts of same provider have separate balances',(){
    final s=OperationsPreview();
    final a=s.addSampleAccount('M-Pesa');
    final e=s.start(Service.refill,a.id,50000,'TEST',payerMethod:'Sample bank funding');
    s.resolve(e,true);expect(a.balance,50000);expect(s.account('WK-01').balance,950000);
  });
  test('pending agency operation prevents duplicate activity or disconnect',(){
    final s=OperationsPreview();
    s.start(Service.cashOut,'WK-01',50000,'TEST');
    expect(()=>s.start(Service.cashIn,'WK-02',50000,'TEST'),throwsStateError);
    expect(()=>s.setConnected('WK-01',false),throwsStateError);
  });
}
