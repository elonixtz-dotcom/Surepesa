import 'agency_applications.dart';
import 'commission_reporting.dart';
import 'connectivity.dart';
import 'preview.dart';

enum OutletRole {
  operator('Operator'), supervisor('Supervisor');
  const OutletRole(this.label);
  final String label;
}

class SampleOperatorAssignment {
  const SampleOperatorAssignment(this.reference,this.role);
  final String reference;
  final OutletRole role;
}

class AgencyOutlet {
  AgencyOutlet._(this.id,this.name,this.scope,this.applications,{required bool main}):_main=main;
  final String id,name;
  final OperationsPreview scope;
  final AgencyApplications applications;
  final bool _main;
  bool _openingRecorded=false;
  final List<SampleOperatorAssignment> _assignments=[];
  List<SampleOperatorAssignment> get assignments=>List.unmodifiable(_assignments);
  bool get canRecordOpening=>!_main&&!_openingRecorded&&scope.entries.isEmpty;
  /// Test setup only. Never move funds between outlets.
  void recordSampleOpening({required int cash,required int reserve,required bool confirmed}){
    if(!canRecordOpening||!confirmed||!scope.dataAvailable||cash<0||reserve<0||
      cash>1000000000||reserve>1000000000)throw StateError('Opening test position is not available.');
    scope.cash=cash;scope.refillReserve=reserve;scope.countedCash=null;_openingRecorded=true;
  }
  /// Local assignment metadata, not a login, entitlement or provider approval.
  void assignSampleOperator(String reference,OutletRole role){
    final ref=reference.trim().toUpperCase();
    if(!RegExp(r'^SAMPLE-[A-Z0-9-]{1,30}$').hasMatch(ref)||
      _assignments.any((a)=>a.reference==ref))throw StateError('Use a unique SAMPLE-operator reference for this outlet.');
    _assignments.add(SampleOperatorAssignment(ref,role));
  }
  void removeSampleOperator(SampleOperatorAssignment assignment){
    if(!_assignments.remove(assignment))throw StateError('Assignment unavailable.');
  }
}

/// The default main outlet preserves the existing individual Wakala workspace.
/// All totals are reporting only; accounts and records are not pooled.
class AgencyNetwork {
  AgencyNetwork(OperationsPreview main,AgencyApplications applications){
    if(!main.wakala||main.outletKey!=null)throw ArgumentError('Main Wakala workspace required');
    _outlets.add(AgencyOutlet._('MAIN','Main outlet',main,applications,main:true));
  }
  final List<AgencyOutlet> _outlets=[];
  int _next=1;
  List<AgencyOutlet> get outlets=>List.unmodifiable(_outlets);
  String _activeId='MAIN';
  AgencyOutlet get active=>_outlets.firstWhere((o)=>o.id==_activeId);
  void select(String id){
    if(!_outlets.any((o)=>o.id==id))throw StateError('Outlet unavailable');
    _activeId=id;
  }
  AgencyOutlet create(String name){
    final label=name.trim();
    if(label.length<2||label.length>40||_outlets.any((o)=>o.name.toLowerCase()==label.toLowerCase())){
      throw StateError('Enter a unique outlet name (2–40 characters).');
    }
    final id='OUT-'+(_next++).toString();
    final scope=OperationsPreview(outletKey:id)..environment=active.scope.environment;
    final outlet=AgencyOutlet._(id,label,scope,AgencyApplications(),main:false);
    _outlets.add(outlet);
    return outlet;
  }
  void setEnvironment(SampleEnvironment environment){
    for(final outlet in _outlets){outlet.scope.environment=environment;}
  }
  int get totalFloat=>_outlets.fold(0,(n,o)=>n+o.scope.totalFloat);
  int get totalCash=>_outlets.fold(0,(n,o)=>n+o.scope.cash);
  int get volume=>_outlets.fold(0,(n,o)=>n+o.scope.agencyVolume);
  CommissionReport get commissionReport => CommissionReport(
    _outlets.expand((outlet) => outlet.scope.commissionReport.records),
  );
  int get operatorAssignments=>_outlets.fold(0,(n,o)=>n+o.assignments.length);
}
