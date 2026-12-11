import 'package:flutter_test/flutter_test.dart';
import 'package:surepesa/operations/preview.dart';

void main() {
  test('withdrawal must be confirmed and cash handover happens once', () {
    final s=OperationsPreview();
    final entry=s.start(Service.cashOut,'M-Pesa',50000,'TEST');
    s.recordCash(entry);
    expect(s.cash,1200000);
    s.resolve(entry,true);
    expect(s.float['M-Pesa'],1000000);
    expect(s.cash,1200000);
    s.resolve(entry,true);
    s.recordCash(entry);
    s.recordCash(entry);
    expect(s.cash,1150000);
    expect(s.float['M-Pesa'],1000000);
  });
  test('insufficient electronic float and cash fail closed', () {
    final s=OperationsPreview();
    expect(() => s.start(Service.cashIn,'Mixx by Yas',100000,'TEST'),throwsStateError);
    expect(() => s.start(Service.cashOut,'M-Pesa',1300000,'TEST'),throwsStateError);
  });
  test('failed provider result changes no money', () {
    final s=OperationsPreview();
    final e=s.start(Service.bill,'M-Pesa',20000,'TEST');
    s.resolve(e,false);
    expect(s.cash,1200000);
    expect(s.float['M-Pesa'],950000);
  });
  test('replenishment debits separate sample funding reserve once', () {
    final s=OperationsPreview();
    final e=s.start(Service.refill,'Mixx by Yas',420000,'TEST');
    s.resolve(e,true); s.resolve(e,true);
    expect(s.float['Mixx by Yas'],500000);
    expect(s.refillReserve,580000);
    expect(s.cash,1200000);
  });
  test('business payment requests do not move agent float or cash', () {
    final s=OperationsPreview();
    final e=s.start(Service.pushBill,'M-Pesa',85000,'TEST');
    s.resolve(e,true);
    expect(s.collected,85000);
    expect(s.float['M-Pesa'],950000);
    expect(s.cash,1200000);
  });
  test('pending request prevents another request and connection changes', () {
    final s=OperationsPreview();
    s.start(Service.cashOut,'M-Pesa',50000,'TEST');
    expect(() => s.start(Service.cashIn,'M-Pesa',50000,'TEST'),throwsStateError);
    expect(() => s.setConnected('M-Pesa',false),throwsStateError);
  });
}
