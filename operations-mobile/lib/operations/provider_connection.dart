import 'connectivity.dart';

bool isAgencyBank(String provider)=>const ['NBC','CRDB','NMB'].contains(provider);

/// Synthetic sample input, not an actual provider credential or entitlement.
class SampleProviderFixture {
  const SampleProviderFixture({required this.accountId,required this.provider,
    required this.label,required this.wakala,required this.floatTzs,this.newAgency=false,
    this.authorizationGeneration=0});
  final String accountId,provider,label;
  final bool wakala,newAgency;
  final int? floatTzs;
  final int authorizationGeneration;
  bool get requiresBankDevice=>wakala&&isAgencyBank(provider);
}

enum SampleProviderOutcome {
  approved('Approved'), pending('Pending review'), denied('Denied'), unavailable('Unavailable');
  const SampleProviderOutcome(this.label);
  final String label;
}
enum ProviderLinkStage {
  authorization, verifying, pending, denied, unavailable, deviceActivation, synchronizing, ready
}

class SampleImportedRecord {
  const SampleImportedRecord({required this.reference,required this.description,
    required this.amountTzs,required this.occurredAt,this.feeTzs,this.commissionTzs});
  final String reference,description;
  final int amountTzs;
  final DateTime occurredAt;
  final int? feeTzs,commissionTzs;
}

/// Historical observation only. No new transaction or balance adjustment.
class SampleProviderSnapshot {
  SampleProviderSnapshot._(this.fixture,this.syncedAt,List<SampleImportedRecord> history,{this.sampleDeviceReference})
    :history=List.unmodifiable(history);
  final SampleProviderFixture fixture;
  final DateTime syncedAt;
  final List<SampleImportedRecord> history;
  final String? sampleDeviceReference;
  bool get bankDeviceActivated=>fixture.requiresBankDevice&&sampleDeviceReference!=null;
  String get agencyReference=>'SAMPLE-'+fixture.accountId;
  String get source=>'Synthetic '+fixture.provider+' response';
  List<String> get permissions=>fixture.requiresBankDevice
    ?const ['Cash deposit','Cardless withdrawal','Bank transfer','Bills']
    :fixture.wakala
    ?const ['Cash in','Cash out','Send money','Bills','Airtime','Float replenishment']
    :const ['Collections','QR intent','Settlement reporting','Eligible refunds'];
  bool matches({required String accountId,required String provider,required bool wakala,
    int authorizationGeneration=0})=>fixture.accountId==accountId&&fixture.provider==provider&&
      fixture.wakala==wakala&&fixture.authorizationGeneration==authorizationGeneration;
}

class SampleProviderConnection {
  SampleProviderConnection(this.fixture,{DateTime Function()? clock}):_clock=clock??DateTime.now;
  final SampleProviderFixture fixture;
  final DateTime Function() _clock;
  ProviderLinkStage _stage=ProviderLinkStage.authorization;
  SampleProviderSnapshot? _snapshot;
  String? _sampleDeviceReference;
  ProviderLinkStage get stage=>_stage;
  SampleProviderSnapshot? get snapshot=>_snapshot;
  bool get canAuthorize=>[
    ProviderLinkStage.authorization,ProviderLinkStage.pending,ProviderLinkStage.denied,ProviderLinkStage.unavailable,
  ].contains(_stage);
  bool _hasData(TransactionChannel? channel)=>channel?.carriesHttps??false;

  void authorize(TransactionChannel? channel){
    if(!canAuthorize)throw StateError('Sample authorization is already in progress or completed.');
    _sampleDeviceReference=null;
    _stage=_hasData(channel)?ProviderLinkStage.verifying:ProviderLinkStage.unavailable;
  }
  void receive(SampleProviderOutcome outcome,TransactionChannel? channel){
    if(_stage!=ProviderLinkStage.verifying)throw StateError('Start sample authorization first.');
    if(!_hasData(channel)){_stage=ProviderLinkStage.unavailable;return;}
    _stage=switch(outcome){
      SampleProviderOutcome.approved=>fixture.requiresBankDevice?ProviderLinkStage.deviceActivation:ProviderLinkStage.synchronizing,
      SampleProviderOutcome.pending=>ProviderLinkStage.pending,
      SampleProviderOutcome.denied=>ProviderLinkStage.denied,
      SampleProviderOutcome.unavailable=>ProviderLinkStage.unavailable,
    };
  }
  /// Explicit local fixture confirmation; not a bank terminal credential or hardware identity.
  void activateSampleBankDevice(TransactionChannel? channel){
    if(!fixture.requiresBankDevice||_stage!=ProviderLinkStage.deviceActivation)throw StateError('Bank approval is required before sample device activation.');
    if(!_hasData(channel)){_stage=ProviderLinkStage.unavailable;return;}
    final generation=fixture.authorizationGeneration;
    _sampleDeviceReference='TEST-DEVICE-${fixture.accountId}${generation==0?'':'-R$generation'}';
    _stage=ProviderLinkStage.synchronizing;
  }
  void synchronize(TransactionChannel? channel){
    if(_stage!=ProviderLinkStage.synchronizing)throw StateError('Provider approval is required before synchronization.');
    if(!_hasData(channel)){_stage=ProviderLinkStage.unavailable;return;}
    final now=_clock();
    // Stable sample record identity; not a new payment. All values are fixtures.
    _snapshot=SampleProviderSnapshot._(fixture,now,[
      if(!fixture.newAgency)
      SampleImportedRecord(reference:'SAMPLE-HISTORY-'+fixture.accountId,
        description:fixture.wakala?'Previous sample cash-in':'Previous sample collection',
        amountTzs:fixture.wakala?5000:25000,occurredAt:now.subtract(const Duration(days:1)),
        feeTzs:fixture.wakala?100:null,commissionTzs:fixture.wakala?50:null),
    ],sampleDeviceReference:_sampleDeviceReference);
    _stage=ProviderLinkStage.ready;
  }
}
