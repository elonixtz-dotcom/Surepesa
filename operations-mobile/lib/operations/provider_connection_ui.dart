import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import 'connectivity.dart';
import 'provider_connection.dart';
import 'provider_mark.dart';
import '../widgets/prism_journey.dart';
import 'workspace_insights.dart';

Future<SampleProviderSnapshot?> showSampleProviderConnection(BuildContext context,{
  required SampleProviderFixture fixture,required TransactionChannel? Function() channel,
  bool recovery=false,bool hideFinancialDetails=false,
})=>Navigator.of(context).push<SampleProviderSnapshot>(MaterialPageRoute(builder:(_)=>
  _ProviderConnectDialog(fixture:fixture,channel:channel,recovery:recovery,
    hideFinancialDetails:hideFinancialDetails)));

class _ProviderConnectDialog extends StatefulWidget{
  const _ProviderConnectDialog({required this.fixture,required this.channel,
    required this.recovery,required this.hideFinancialDetails});
  final SampleProviderFixture fixture;
  final TransactionChannel? Function() channel;
  final bool recovery,hideFinancialDetails;
  @override
  State<_ProviderConnectDialog> createState()=>_ProviderConnectDialogState();
}
class _ProviderConnectDialogState extends State<_ProviderConnectDialog>{
  late final _flow=SampleProviderConnection(widget.fixture);
  SampleProviderOutcome _outcome=SampleProviderOutcome.approved;
  bool get _busy=>_flow.stage==ProviderLinkStage.verifying||_flow.stage==ProviderLinkStage.synchronizing;
  bool get _bank=>widget.fixture.requiresBankDevice;
  Future<void> _activateBank()async{
    if(_flow.stage!=ProviderLinkStage.deviceActivation)return;
    final reduced=MediaQuery.of(context).disableAnimations;
    setState(()=>_flow.activateSampleBankDevice(widget.channel()));
    await _finishSync(reduced);
  }
  Future<void> _finishSync(bool reduced)async{
    if(_flow.stage!=ProviderLinkStage.synchronizing)return;
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:1250));
    if(!mounted)return;
    setState(()=>_flow.synchronize(widget.channel()));
  }
  Future<void> _connect()async{
    if(!_flow.canAuthorize)return;
    setState(()=>_flow.authorize(widget.channel()));
    if(_flow.stage!=ProviderLinkStage.verifying)return;
    final reduced=MediaQuery.of(context).disableAnimations;
    // Only the local fixture has simulated response latency. Real adapters
    // must await their authoritative response rather than use timers.
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:1050));
    if(!mounted)return;
    setState(()=>_flow.receive(_outcome,widget.channel()));
    await _finishSync(reduced);
  }
  String get _title=>switch(_flow.stage){
    ProviderLinkStage.authorization=>widget.recovery?'Verify replacement access':widget.fixture.newAgency?'Activate approved agency':_bank?'Connect bank agency':'Connect your account',
    ProviderLinkStage.deviceActivation=>'Register this phone',
    ProviderLinkStage.verifying=>'Verifying account',
    ProviderLinkStage.synchronizing=>'Synchronizing your workspace',
    ProviderLinkStage.ready=>widget.recovery?'Access ready to restore':'You’re connected',
    ProviderLinkStage.pending=>'Verification pending',
    ProviderLinkStage.denied=>'Authorization denied',
    ProviderLinkStage.unavailable=>'Connection unavailable',
  };
  String get _message=>switch(_flow.stage){
    ProviderLinkStage.authorization=>widget.recovery?'Request a fresh test provider approval for the replacement device. This uses the existing sample account.':widget.fixture.newAgency?'This approved sample application still needs provider activation. No real agency credentials are issued.':_bank?'Request test approval for your existing bank agency. Real authorization must come from the bank.':'Authorize access to your existing test account. Your provider handles real authorization.',
    ProviderLinkStage.deviceActivation=>'Sample bank approval received. Confirm this test session as a phone registration. No real device credential or OTP is issued.',
    ProviderLinkStage.verifying=>'Checking account ownership and permissions.',
    ProviderLinkStage.synchronizing=>'Preparing account profile, float and history.',
    ProviderLinkStage.ready=>widget.recovery?'Sample provider approval is complete. Restore your existing account in this workspace.':'Your sample account is ready. Add more providers later.',
    ProviderLinkStage.pending=>'The sample provider has not approved this account. Retry or choose another provider.',
    ProviderLinkStage.denied=>'No account was connected. You can retry authorization or go back.',
    ProviderLinkStage.unavailable=>'A normal or zero-rated data route is required for linking. Retry when available.',
  };
  int get _stage=>switch(_flow.stage){
    ProviderLinkStage.verifying=>1,ProviderLinkStage.deviceActivation=>2,
    ProviderLinkStage.synchronizing=>_bank?3:2,
    ProviderLinkStage.ready=>_bank?4:3,_=>0,
  };
  @override
  Widget build(BuildContext context){
    final snapshot=_flow.snapshot;
    return PopScope(canPop:!_busy,child:Scaffold(backgroundColor:SpColors.ground,
      appBar:AppBar(title:Text(widget.fixture.provider),leading:IconButton(
        tooltip:'Back',onPressed:_busy?null:()=>Navigator.pop(context),icon:const Icon(Icons.arrow_back_rounded))),
      body:PrismScene(stage:_stage,accent:providerAccent(widget.fixture.provider),
        child:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:460),
          child:Column(children:[
            Padding(padding:const EdgeInsets.fromLTRB(18,18,18,6),
              child:JourneyStations(labels:_bank?const ['Request','Verify','Device','Sync','Ready']:const ['Authorize','Verify','Sync','Ready'],active:_stage)),
            Expanded(child:ListView(padding:const EdgeInsets.fromLTRB(22,18,22,12),children:[
              JourneyTransition(child:Column(key:ValueKey(_flow.stage),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Align(alignment:Alignment.centerLeft,child:ProviderMark(widget.fixture.provider,width:94,height:60)),
                const SizedBox(height:22),
                if(snapshot!=null)const Center(child:CompletionCue(success:true,pending:false))
                else if(_busy)const Center(child:Padding(padding:EdgeInsets.all(12),child:CircularProgressIndicator())),
                const SizedBox(height:14),
                Text(_title,style:Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height:9),Text(_message,style:const TextStyle(color:SpColors.ink2,height:1.4)),
                const SizedBox(height:20),
                Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.white,
                  borderRadius:BorderRadius.circular(14),border:Border.all(color:SpColors.border)),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text(widget.fixture.provider,style:const TextStyle(fontWeight:FontWeight.w800)),
                    const SizedBox(height:5),Text(widget.hideFinancialDetails?'Sample account':widget.fixture.label),
                    Text(_bank?'Bank agency · test session':widget.fixture.wakala?'Wakala account':'Business account',style:const TextStyle(fontSize:12,color:SpColors.ink2)),
                    if(snapshot?.bankDeviceActivated==true)...[const SizedBox(height:8),
                      const Text('Test phone registration ready',style:TextStyle(color:SpColors.positive,fontSize:12)),
                      if(!widget.hideFinancialDetails)Text(snapshot!.sampleDeviceReference!,style:const TextStyle(fontSize:12))],
                    if(!widget.hideFinancialDetails&&snapshot?.fixture.floatTzs!=null)...[const Divider(height:22),
                      Text(widget.recovery?'Current test float':'Opening test float',style:const TextStyle(fontSize:12,color:SpColors.ink2)),
                      Text(_tzs(snapshot!.fixture.floatTzs!),style:moneyStyle(size:24))],
                  ])),
                if(snapshot==null&&!_busy&&_flow.stage!=ProviderLinkStage.deviceActivation)...[
                  const SizedBox(height:10),
                  ExpansionTile(tilePadding:EdgeInsets.zero,title:const Text('Test provider response',style:TextStyle(fontSize:12)),
                    children:[DropdownButton<SampleProviderOutcome>(value:_outcome,isExpanded:true,
                      items:SampleProviderOutcome.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
                      onChanged:(v){if(v!=null)setState(()=>_outcome=v);})]),
                ],
                if(snapshot==null)const Padding(padding:EdgeInsets.only(top:10),child:Text('Test account only. Never enter a provider PIN.',style:TextStyle(color:SpColors.inkMuted,fontSize:12))),
              ])),
            ])),
            Padding(padding:const EdgeInsets.fromLTRB(18,8,18,14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              FilledButton(onPressed:snapshot!=null?()=>Navigator.pop(context,snapshot):_flow.stage==ProviderLinkStage.deviceActivation?_activateBank:_flow.canAuthorize?_connect:null,
                child:Text(snapshot!=null?(widget.recovery?'Restore sample account':'Open workspace'):_busy?'Connecting…':_flow.stage==ProviderLinkStage.deviceActivation?'Activate test phone':_flow.stage==ProviderLinkStage.authorization?(widget.recovery?'Request test recovery approval':_bank?'Request bank approval':'Authorize test account'):'Retry verification')),
              if(!_busy&&snapshot==null)TextButton(onPressed:()=>Navigator.pop(context),child:Text(widget.recovery?'Continue later':'Choose another provider')),
            ])),
          ]))))),
    ));
  }
}

String _tzs(int amount)=>'TZS '+NumberFormat.decimalPattern('en_US').format(amount);
class SampleProviderDetails extends StatelessWidget{
  const SampleProviderDetails({super.key,required this.snapshot});
  final SampleProviderSnapshot snapshot;
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(snapshot.source,style:const TextStyle(color:SpColors.ink2,fontSize:12)),
    Text(snapshot.agencyReference),
    if(snapshot.bankDeviceActivated)Text('Test phone registration: '+snapshot.sampleDeviceReference!),
    Text('Sample synchronized: '+DateFormat('dd MMM · HH:mm:ss').format(snapshot.syncedAt.toLocal()),style:const TextStyle(fontSize:12)),
    if(snapshot.fixture.floatTzs!=null)Text('Float at connection: '+_tzs(snapshot.fixture.floatTzs!)),
    const SizedBox(height:8),
    Text('Sample permissions: '+snapshot.permissions.join(', '),style:const TextStyle(fontSize:12)),
    const SizedBox(height:10),
    const Text('Imported sample history',style:TextStyle(fontWeight:FontWeight.w700)),
    if(snapshot.history.isEmpty)const Text('No previous history for a newly opened sample agency.',style:TextStyle(fontSize:12)),
    for(final entry in snapshot.history)...[
      Text(entry.description+' · '+_tzs(entry.amountTzs)),
      Text(entry.reference,style:const TextStyle(fontSize:11,color:SpColors.ink2)),
      if(entry.feeTzs case final fee?)
        Text('Fixture fee: ${_tzs(fee)}',style:const TextStyle(fontSize:12)),
      if(snapshot.fixture.wakala)...[
        if(entry.commissionTzs case final amount?)
          Text('Fixture commission: ${_tzs(amount)}',style:const TextStyle(fontSize:12))
        else
          const Text('Fixture commission: Not reported',style:TextStyle(fontSize:12)),
      ],
    ],
    const SizedBox(height:8),
    const Text('Illustrative values only; not actual provider tariffs or commission rates. Imported history does not change balances or transaction totals.',style:TextStyle(color:SpColors.warning,fontSize:11)),
  ]);
}
