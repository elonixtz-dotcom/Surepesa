import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';
import 'package:surepesa/operations/connectivity.dart';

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
    final e=s.start(Service.collection,'BZ-04',85000,'TEST');
    s.resolve(e,true);expect(s.collected,0);
    s.beginCheckout(e,'M-Pesa');expect(e.provider,'CRDB');expect(e.payerMethod,'M-Pesa');
    s.resolve(e,true);s.resolve(e,true);
    expect(s.collected,85000);expect(s.account('BZ-04').balance,0);
  });
  test('business can create concurrent requests but cannot operate agency float',(){
    final s=OperationsPreview(wakala:false);
    s.start(Service.collection,'BZ-01',1000,'ONE');s.start(Service.collection,'BZ-02',2000,'TWO');
    expect(s.pendingCount,2);
    expect(()=>s.start(Service.cashIn,'BZ-01',50000,'THREE'),throwsStateError);
  });
  test('agency and business scopes are separate',(){
    final a=OperationsPreview(),b=OperationsPreview(wakala:false);
    final e=b.start(Service.collection,'BZ-01',85000,'TEST');
    b.beginCheckout(e,'M-Pesa');b.resolve(e,true);
    expect(b.collected,85000);expect(a.collected,0);expect(a.account('WK-01').balance,950000);
    expect(()=>a.start(Service.collection,'WK-01',1000,'TEST'),throwsStateError);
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
  test('offline simulation does not change balances or complete pending operations',(){
    final s=OperationsPreview();
    final e=s.start(Service.cashOut,'WK-01',50000,'TEST');
    s.environment=SampleEnvironment.noNetwork;
    expect(()=>s.resolve(e,true),throwsStateError);
    expect(()=>s.recordCash(e),throwsStateError);
    expect(()=>s.addSampleAccount('NMB'),throwsStateError);
    expect(e.status,PreviewStatus.pending);
    expect(s.account('WK-01').balance,950000);
    expect(s.cash,1200000);
    s.environment=SampleEnvironment.withoutBundle;s.resolve(e,true);s.recordCash(e);
    expect(s.cash,1150000);
  });
  test('gross refunds and settlement remain separate from wallet balances',(){
    final s=OperationsPreview(wakala:false);
    final a=s.start(Service.collection,'BZ-01',50000,'ONE');
    final b=s.start(Service.qr,'BZ-02',30000,'TWO');
    s.beginCheckout(a,'Card payment');s.resolve(a,true);
    s.beginCheckout(b,'M-Pesa');s.resolve(b,true);
    s.refundSample(a);s.settleSample(b);
    expect(s.collected,80000);expect(s.refundedTotal,50000);
    expect(s.netCollections,30000);expect(s.settledTotal,30000);
    expect(s.awaitingSettlement,0);
    expect(s.account('BZ-01').balance,0);
    expect(()=>s.refundSample(a),throwsStateError);
    expect(()=>s.refundSample(b),throwsStateError);
    expect(()=>s.settleSample(b),throwsStateError);
  });
  test('cash count is an observation, not a balance adjustment',(){
    final s=OperationsPreview();s.recordCashCount(1190000);
    expect(s.cashDifference,-10000);expect(s.cash,1200000);
    final e=s.start(Service.cashOut,'WK-01',50000,'ONE');
    expect(()=>s.recordCashCount(1150000),throwsStateError);
    s.resolve(e,true);s.recordCash(e);
    expect(s.countedCash,isNull);
  });
  test('all four network environments select the intended route',(){
    expect(SampleEnvironment.withBundle.channel,TransactionChannel.data);
    expect(SampleEnvironment.withoutBundle.channel,TransactionChannel.zeroRated);
    expect(SampleEnvironment.dataUnavailable.channel,TransactionChannel.ussd);
    expect(SampleEnvironment.noNetwork.channel,isNull);
    expect(const NetworkCapabilities(network:true).channel,isNull);
    expect(const NetworkCapabilities(network:false,https:true).channel,isNull);
  });
  test('no-bundle agency operations use the same financial state',(){
    final s=OperationsPreview()..environment=SampleEnvironment.withoutBundle;
    final e=s.start(Service.cashIn,'WK-01',50000,'SAMPLE-IN');
    s.resolve(e,true);
    expect(e.createdVia,TransactionChannel.zeroRated);
    expect(s.cash,1250000);expect(s.account('WK-01').balance,900000);
  });
  test('no-bundle business QR and collection use the same ledger',(){
    final s=OperationsPreview(wakala:false)..environment=SampleEnvironment.withoutBundle;
    final e=s.start(Service.qr,'BZ-01',20000,'SAMPLE-QR');
    s.beginCheckout(e,'M-Pesa');s.resolve(e,true);
    expect(s.collected,20000);expect(e.createdVia,TransactionChannel.zeroRated);
  });
  test('channel switch does not duplicate the original withdrawal or cash handover',(){
    final s=OperationsPreview();
    const key='sample-instruction-0001';
    final e=s.start(Service.cashOut,'WK-01',50000,'SAMPLE-OUT',requestKey:key);
    s.environment=SampleEnvironment.withoutBundle;
    expect(identical(e,s.start(Service.cashOut,'WK-01',50000,'SAMPLE-OUT',requestKey:key)),true);
    s.environment=SampleEnvironment.noNetwork;
    expect(()=>s.resolve(e,true),throwsStateError);
    s.environment=SampleEnvironment.dataUnavailable;
    s.resolve(e,true);s.resolve(e,true);s.recordCash(e);s.recordCash(e);
    expect(s.entries.length,1);expect(e.lastChannel,TransactionChannel.ussd);
    expect(s.cash,1150000);expect(s.account('WK-01').balance,1000000);
    expect(()=>s.start(Service.cashOut,'WK-01',60000,'SAMPLE-OUT',requestKey:key),throwsStateError);
    expect(()=>s.addSampleAccount('NMB'),throwsStateError);
  });
  test('USSD supports collection instructions but not QR creation or card entry',(){
    final s=OperationsPreview(wakala:false)..environment=SampleEnvironment.dataUnavailable;
    expect(()=>s.start(Service.qr,'BZ-01',1000,'SAMPLE-QR'),throwsStateError);
    expect(()=>s.recordExternalSample('BZ-01',1000,'SAMPLE-E'),throwsStateError);
    final e=s.start(Service.collection,'BZ-01',25000,'SAMPLE-SALE');
    expect(()=>s.beginCheckout(e,'Card payment'),throwsStateError);
    s.beginCheckout(e,'M-Pesa');s.resolve(e,true);
    expect(s.collected,25000);
    s.environment=SampleEnvironment.noNetwork;
    expect(()=>s.refundSample(e),throwsStateError);
  });

}
