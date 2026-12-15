import 'preview.dart';
import 'provider_connection.dart';

enum AgencyApplicationStatus {
  pending('Pending review'), approved('Approved · activate'), denied('Not approved'), activated('Account activated');
  const AgencyApplicationStatus(this.label);
  final String label;
}

/// Synthetic application metadata only. No actual identity documents, SIM,
/// provider credentials, external request, or capital verification is stored.
class SampleAgencyApplication {
  SampleAgencyApplication._(this.id,this.provider,this.businessRef,this.businessType,this.declaredCapital);
  final String id,provider,businessRef,businessType;
  final int declaredCapital;
  AgencyApplicationStatus _status=AgencyApplicationStatus.pending;
  AgencyApplicationStatus get status=>_status;
  String? _accountId;
  String? get accountId=>_accountId;
}

class AgencyApplications {
  static const businessTypes=['Individual','Registered business','Company'];
  final List<SampleAgencyApplication> _records=[];
  List<SampleAgencyApplication> get records=>List.unmodifiable(_records);
  SampleAgencyApplication submit(OperationsPreview scope,{required String provider,required String businessRef,
    required String businessType,required int capital,required bool confirmed}){
    if(!scope.wakala||!scope.dataAvailable||!confirmed||!OperationsPreview.providers.contains(provider)||provider=='Selcom'||
      !businessTypes.contains(businessType)||!RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(businessRef)||
      capital<=0||capital>1000000000)throw StateError('Complete the synthetic Wakala application on a data route.');
    if(_records.any((a)=>a.provider==provider&&a.businessRef==businessRef&&a.status!=AgencyApplicationStatus.denied)){
      throw StateError('Review the existing application for this provider first.');
    }
    final a=SampleAgencyApplication._('TEST-APP-'+(_records.length+1).toString(),provider,businessRef,businessType,capital);
    _records.insert(0,a);
    return a;
  }
  void review(OperationsPreview scope,SampleAgencyApplication a,{required bool approved}){
    if(!scope.wakala||!scope.dataAvailable||!_records.contains(a)||a.status!=AgencyApplicationStatus.pending){
      throw StateError('A pending sample application and data route are required.');
    }
    a._status=approved?AgencyApplicationStatus.approved:AgencyApplicationStatus.denied;
  }
  SampleAccount candidate(OperationsPreview scope,SampleAgencyApplication a){
    if(!scope.wakala||!_records.contains(a)||a.status!=AgencyApplicationStatus.approved){
      throw StateError('Sample provider approval is required before activation.');
    }
    return scope.sampleAccountCandidate(a.provider,newAgency:true);
  }
  SampleAccount activate(OperationsPreview scope,SampleAgencyApplication a,SampleProviderSnapshot snapshot){
    final c=candidate(scope,a);
    if(!snapshot.fixture.newAgency||!snapshot.matches(accountId:c.id,provider:c.provider,wakala:true)||
      snapshot.fixture.floatTzs!=0||snapshot.history.isNotEmpty){
      throw StateError('Use the verified new-agency activation response.');
    }
    final account=scope.addVerifiedSampleAccount(snapshot);
    a._accountId=account.id;
    a._status=AgencyApplicationStatus.activated;
    return account;
  }
}
