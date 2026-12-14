import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import 'connectivity.dart';
import 'provider_connection.dart';
import 'provider_mark.dart';

Future<SampleProviderSnapshot?> showSampleProviderConnection(BuildContext context,{
  required SampleProviderFixture fixture,required TransactionChannel? Function() channel,
})=>showDialog<SampleProviderSnapshot>(context:context,barrierDismissible:false,builder:(_)=>
  _ProviderConnectDialog(fixture:fixture,channel:channel));

class _ProviderConnectDialog extends StatefulWidget{
  const _ProviderConnectDialog({required this.fixture,required this.channel});
  final SampleProviderFixture fixture;
  final TransactionChannel? Function() channel;
  @override
  State<_ProviderConnectDialog> createState()=>_ProviderConnectDialogState();
}
class _ProviderConnectDialogState extends State<_ProviderConnectDialog>{
  late final _flow=SampleProviderConnection(widget.fixture);
  SampleProviderOutcome _outcome=SampleProviderOutcome.approved;
  bool get _busy=>_flow.stage==ProviderLinkStage.verifying||_flow.stage==ProviderLinkStage.synchronizing;
  Future<void> _connect()async{
    if(!_flow.canAuthorize)return;
    setState(()=>_flow.authorize(widget.channel()));
    if(_flow.stage!=ProviderLinkStage.verifying)return;
    await Future<void>.delayed(const Duration(milliseconds:450));
    if(!mounted)return;
    setState(()=>_flow.receive(_outcome,widget.channel()));
    if(_flow.stage!=ProviderLinkStage.synchronizing)return;
    await Future<void>.delayed(const Duration(milliseconds:450));
    if(!mounted)return;
    setState(()=>_flow.synchronize(widget.channel()));
  }
  String get _message=>switch(_flow.stage){
    ProviderLinkStage.authorization=>'Authorize access to this existing synthetic provider account. A real partner would handle authorization through its approved channel.',
    ProviderLinkStage.verifying=>'Checking sample account ownership and permissions…',
    ProviderLinkStage.synchronizing=>'Loading sample profile, float and permitted historical records…',
    ProviderLinkStage.ready=>'Sample verification and synchronization complete.',
    ProviderLinkStage.pending=>'Provider review pending. This account is not connected. Retry or choose another.',
    ProviderLinkStage.denied=>'Provider authorization denied. No account has been connected.',
    ProviderLinkStage.unavailable=>'Provider or data route unavailable. Normal or zero-rated HTTPS is required for sample enrollment.',
  };
  double get _progress=>switch(_flow.stage){
    ProviderLinkStage.authorization=>0.2,ProviderLinkStage.verifying=>0.45,
    ProviderLinkStage.synchronizing=>0.8,ProviderLinkStage.ready=>1.0,_=>0.35,
  };
  @override
  Widget build(BuildContext context){
    final snapshot=_flow.snapshot;
    return AlertDialog(
      title:Row(children:[ProviderMark(widget.fixture.provider,width:62,height:42),const SizedBox(width:10),Expanded(child:Text('Connect '+widget.fixture.provider))]),
      content:SizedBox(width:400,child:SingleChildScrollView(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
          const Text('Test authorization · never enter provider credentials',style:TextStyle(color:SpColors.warning,fontSize:11)),
          const SizedBox(height:12),
          Text(widget.fixture.label,style:Theme.of(context).textTheme.titleMedium),
          Text(widget.fixture.wakala?'Wakala workspace':'Business workspace'),
          const SizedBox(height:14),
          LinearProgressIndicator(value:_progress,borderRadius:BorderRadius.circular(8)),
          const SizedBox(height:16),
          AnimatedSwitcher(duration:const Duration(milliseconds:220),child:Column(
            key:ValueKey(_flow.stage),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Icon(snapshot!=null?Icons.check_circle_outline:_busy?Icons.sync_rounded:Icons.verified_user_outlined,
                size:40,color:snapshot!=null?SpColors.positive:SpColors.teal),
              const SizedBox(height:10),Text(_message),
            ])),
          if(snapshot!=null)...[
            const SizedBox(height:12),
            Text('Account connected',style:Theme.of(context).textTheme.titleMedium),
            if(snapshot.fixture.floatTzs!=null)Text('Opening test float: '+_tzs(snapshot.fixture.floatTzs!)),
            Text('Profile and history available in Accounts.',style:const TextStyle(color:SpColors.ink2,fontSize:12)),
          ]else if(!_busy)...[
            const SizedBox(height:12),
            ExpansionTile(tilePadding:EdgeInsets.zero,title:const Text('Test provider response',style:TextStyle(fontSize:13)),
              children:[DropdownButton<SampleProviderOutcome>(value:_outcome,isExpanded:true,
                items:SampleProviderOutcome.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
                onChanged:(v){if(v!=null)setState(()=>_outcome=v);})]),
          ],
        ],
      ))),
      actions:[
        TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Cancel')),
        if(snapshot!=null)FilledButton(onPressed:()=>Navigator.pop(context,snapshot),child:const Text('Continue to workspace'))
        else FilledButton(onPressed:_flow.canAuthorize?_connect:null,
          child:Text(_flow.stage==ProviderLinkStage.authorization?'Authorize sample account':'Retry sample verification')),
      ],
    );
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
    Text('Sample synchronized: '+DateFormat('dd MMM · HH:mm:ss').format(snapshot.syncedAt.toLocal()),style:const TextStyle(fontSize:12)),
    if(snapshot.fixture.floatTzs!=null)Text('Float at connection: '+_tzs(snapshot.fixture.floatTzs!)),
    const SizedBox(height:8),
    Text('Sample permissions: '+snapshot.permissions.join(', '),style:const TextStyle(fontSize:12)),
    const SizedBox(height:10),
    const Text('Imported sample history',style:TextStyle(fontWeight:FontWeight.w700)),
    for(final entry in snapshot.history)...[
      Text(entry.description+' · '+_tzs(entry.amountTzs)),
      Text(entry.reference,style:const TextStyle(fontSize:11,color:SpColors.ink2)),
      if(entry.feeTzs!=null)Text('Fixture fee: '+_tzs(entry.feeTzs!)+' · Fixture commission: '+_tzs(entry.commissionTzs!),
        style:const TextStyle(fontSize:12)),
    ],
    const SizedBox(height:8),
    const Text('Illustrative values only; not actual provider tariffs or commission rates. Imported history does not change balances or transaction totals.',style:TextStyle(color:SpColors.warning,fontSize:11)),
  ]);
}
