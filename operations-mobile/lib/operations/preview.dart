/// In-memory fixtures only. No network calls, credentials, live authorizations or ledger posting.
enum Service {
  cashIn('Cash in'), cashOut('Cash out'), send('Send money'),
  electricity('Electricity'), school('School fees'), bill('Bill payment'),
  airtime('Airtime'), refill('Get float'), collection('Payment request'),
  pushBill('PushBill'), link('Payment link');

  const Service(this.label);
  final String label;
  bool get business => this == collection || this == pushBill || this == link;
}

enum PreviewStatus { pending, confirmed, completed, failed }

class PreviewEntry {
  PreviewEntry(this.id, this.service, this.provider, this.amount, this.reference);
  final String id;
  final Service service;
  final String provider;
  final int amount;
  final String reference;
  PreviewStatus status = PreviewStatus.pending;
}

class OperationsPreview {
  static const providers = ['M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa', 'CRDB', 'NBC'];
  final Map<String, int> float = {
    'M-Pesa': 950000, 'Mixx by Yas': 80000, 'Airtel Money': 620000,
    'HaloPesa': 350000, 'CRDB': 450000, 'NBC': 0,
  };
  final Set<String> connected = {'M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa', 'CRDB'};
  int cash = 1200000;
  // A fictional separate funding reserve. Replenishment is not a free credit.
  int refillReserve = 1000000;
  int collected = 0;
  final List<PreviewEntry> entries = [];
  int _next = 1;
  int get totalFloat => float.entries.where((e) => connected.contains(e.key)).fold(0, (sum, e) => sum + e.value);
  bool get unresolved => entries.any((e) => e.status == PreviewStatus.pending || e.status == PreviewStatus.confirmed);

  void setConnected(String provider, bool value) {
    if (!providers.contains(provider)) throw StateError('Unknown provider');
    if (unresolved) throw StateError('Resolve the pending operation before changing connections.');
    if (value) {
      connected.add(provider);
    } else {
      connected.remove(provider);
    }
  }

  PreviewEntry start(Service service, String provider, int amount, String reference) {
    if (!connected.contains(provider)) throw StateError('Choose a sample connected account.');
    if (unresolved) throw StateError('Resolve the current operation first.');
    if (amount < 100 || amount > 10000000) throw StateError('Enter a whole TZS amount from 100 to 10,000,000.');
    if (reference.trim().isEmpty || reference.length > 40) throw StateError('Enter a sample reference.');
    if (service == Service.cashOut && cash < amount) throw StateError('Not enough physical cash.');
    if (service == Service.refill && refillReserve < amount) throw StateError('Sample funding reserve is insufficient.');
    if (!service.business && service != Service.cashOut && service != Service.refill && float[provider]! < amount) {
      throw StateError('Not enough electronic float.');
    }
    final e = PreviewEntry('TEST-${_next++}', service, provider, amount, reference.trim());
    entries.insert(0, e);
    return e;
  }

  void resolve(PreviewEntry e, bool success) {
    if (!entries.contains(e) || e.status != PreviewStatus.pending) return;
    if (!success) {
      e.status = PreviewStatus.failed;
      return;
    }
    if (e.service.business) {
      collected += e.amount;
    } else if (e.service == Service.cashOut) {
      float[e.provider] = float[e.provider]! + e.amount;
      e.status = PreviewStatus.confirmed;
      return;
    } else if (e.service == Service.refill) {
      refillReserve -= e.amount;
      float[e.provider] = float[e.provider]! + e.amount;
    } else {
      cash += e.amount;
      float[e.provider] = float[e.provider]! - e.amount;
    }
    e.status = PreviewStatus.completed;
  }

  void recordCash(PreviewEntry e) {
    if (!entries.contains(e) || e.service != Service.cashOut || e.status != PreviewStatus.confirmed) return;
    if (cash < e.amount) throw StateError('Insufficient physical cash.');
    cash -= e.amount;
    e.status = PreviewStatus.completed;
  }
}
