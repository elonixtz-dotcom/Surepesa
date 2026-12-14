import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'api.dart';
import 'connected_dashboard.dart';
import 'device_sessions.dart';

/// Only constructed with an API from a trusted, identity-bound sandbox session.
/// The default app remains the local sample preview until identity is configured.
class ConnectedOperationsDashboard extends StatefulWidget {
  const ConnectedOperationsDashboard({super.key,required this.api,this.onSessionEnded,this.onSignOut});
  final OperationsApi api;
  final VoidCallback? onSessionEnded,onSignOut;
  @override
  State<ConnectedOperationsDashboard> createState()=>_ConnectedOperationsDashboardState();
}

class _ConnectedOperationsDashboardState extends State<ConnectedOperationsDashboard> {
  late ConnectedDashboardController _controller;
  @override
  void initState(){
    super.initState();
    _controller=ConnectedDashboardController(widget.api)..load();
  }
  @override
  void didUpdateWidget(covariant ConnectedOperationsDashboard oldWidget){
    super.didUpdateWidget(oldWidget);
    if(!identical(oldWidget.api,widget.api)){
      _controller.dispose();
      _controller=ConnectedDashboardController(widget.api)..load();
    }
  }
  @override
  void dispose(){
    _controller.dispose();
    super.dispose();
  }
  Future<void> _devices()async{
    final ended=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(_)=>DeviceSessionsPage(api:widget.api)));
    if(!mounted)return;
    if(ended==true&&widget.onSessionEnded!=null){widget.onSessionEnded!();return;}
    await _controller.load();
  }
  String _kind(OperationsKind kind)=>kind==OperationsKind.wakala?'Wakala':'Business';
  String _status(String value)=>switch(value){
    'CREATED'=>'Awaiting sample customer',
    'AWAITING_PROVIDER'=>'Awaiting sample provider',
    'AWAITING_CASH_HANDOVER'=>'Confirmed — cash handover pending',
    'SIMULATED_CONFIRMED'=>'Sample payment confirmed',
    'SIMULATED_COMPLETED'=>'Sample completed',
    'SIMULATED_FAILED'=>'Sample failed',
    'EXPIRED'=>'Expired',
    'AWAITING_SETTLEMENT'=>'Awaiting sample settlement',
    'SIMULATED_SETTLED'=>'Sample settled',
    'SIMULATED_REFUNDED'=>'Sample refunded',
    _=>value,
  };
  String _failure(ApiFailure kind)=>switch(kind){
    ApiFailure.sessionRequired=>'Sandbox session unavailable or expired. Sign in again through the approved test identity.',
    ApiFailure.unavailable=>'Cannot reach the sandbox. No balances or transactions are available until a successful refresh.',
    _=>'The sandbox data could not be verified. Refresh to try again.',
  };
  Widget _amountRow(String label,BigInt value)=>Padding(
    padding:const EdgeInsets.symmetric(vertical:8),
    child:Row(children:[
      Expanded(child:Text(label)),
      const SizedBox(width:12),
      Flexible(child:Text(displayTzs(value),textAlign:TextAlign.end,style:moneyStyle())),
    ]),
  );
  static const _providers=['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom'];
  static const _methods=['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','Bank payment','Card payment'];
  static const _agencyNames={
    AgencyService.cashIn:'Cash in',AgencyService.cashOut:'Cash out',AgencyService.send:'Send money',
    AgencyService.electricity:'Electricity',AgencyService.school:'School fees',AgencyService.bill:'Bill payment',
    AgencyService.airtime:'Airtime',AgencyService.refill:'Get float',
  };
  Future<void> _run(Future<void> Function() action)async{
    try{await action();}catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Action unavailable. Refresh your workspace and try again.')));
    }
  }
  Future<bool> _confirm(String title,String message)async=>
    await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:Text(message+'\n\nSANDBOX ONLY. No actual money moves.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm sample action'))],
    ))??false;
  Future<String?> _choose(String title,List<String> choices)=>
    showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:Text(title),children:choices.map((v)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,v),child:Text(v))).toList(),
    ));
  Future<void> _addAccount(ConnectedSnapshot s)async{
    final selected=await _choose('Register a synthetic account',_providers.where((p)=>s.scope.kind!=OperationsKind.wakala||p!='Selcom').toList());
    if(mounted&&selected!=null)await _run(()=>_controller.addSampleAccount(s,selected));
  }
  Future<void> _create(ConnectedSnapshot s)async{
    final active=s.accounts.where((a)=>a.active).toList();
    if(active.isEmpty)return;
    final agency=s.scope.kind==OperationsKind.wakala;
    String accountId=active.first.id;
    AgencyService service=AgencyService.cashIn;
    CollectionKind kind=CollectionKind.collection;
    String amount='';
    final approved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change){
      final n=int.tryParse(amount);
      return AlertDialog(title:Text(agency?'New sample operation':'Accept sample payment'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Text('Choose a registered synthetic account. Do not enter real customer identifiers.'),
          const SizedBox(height:12),
          DropdownButton<String>(value:accountId,isExpanded:true,
            items:active.map((a)=>DropdownMenuItem(value:a.id,child:Text(a.provider+' · '+a.reference,overflow:TextOverflow.ellipsis))).toList(),
            onChanged:(v){if(v!=null)change(()=>accountId=v);}),
          if(agency)DropdownButton<AgencyService>(value:service,isExpanded:true,
            items:_agencyNames.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
            onChanged:(v){if(v!=null)change(()=>service=v);})
          else DropdownButton<CollectionKind>(value:kind,isExpanded:true,
            items:const [DropdownMenuItem(value:CollectionKind.collection,child:Text('Collection')),DropdownMenuItem(value:CollectionKind.qr,child:Text('QR intent (sample)'))],
            onChanged:(v){if(v!=null)change(()=>kind=v);}),
          const SizedBox(height:12),
          TextField(key:const ValueKey('sample-amount'),keyboardType:TextInputType.number,
            inputFormatters:[FilteringTextInputFormatter.digitsOnly,LengthLimitingTextInputFormatter(8)],
            decoration:const InputDecoration(labelText:'Amount (TZS)',helperText:'100 to 10,000,000'),
            onChanged:(v)=>change(()=>amount=v)),
          const SizedBox(height:12),
          const Text('Sample instruction only. A separate provider outcome is required.'),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:n==null||n<100||n>10000000?null:()=>Navigator.pop(ctx,true),child:const Text('Create sample'))],
      );
    }));
    if(!mounted||approved!=true)return;
    final n=int.parse(amount);
    if(agency){await _run(()=>_controller.startAgency(s,accountId,service,n));}
    else{await _run(()=>_controller.createCollection(s,accountId,kind,n));}
  }
  Future<void> _cashCount(ConnectedSnapshot s)async{
    String amount='';
    final approved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change){
      final n=int.tryParse(amount);
      return AlertDialog(title:const Text('Sample cash count'),
        content:Column(mainAxisSize:MainAxisSize.min,children:[
          const Text('Record an observation. This does not adjust the expected cash balance.'),
          const SizedBox(height:12),
          TextField(key:const ValueKey('sample-count'),keyboardType:TextInputType.number,
            inputFormatters:[FilteringTextInputFormatter.digitsOnly,LengthLimitingTextInputFormatter(10)],
            decoration:const InputDecoration(labelText:'Counted cash (TZS)'),onChanged:(v)=>change(()=>amount=v)),
        ]),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:n==null||n<0||n>1000000000?null:()=>Navigator.pop(ctx,true),child:const Text('Record sample count'))],
      );
    }));
    if(mounted&&approved==true)await _run(()=>_controller.recordCashCount(s,int.parse(amount)));
  }
  Widget _recordActions(ConnectedSnapshot s,ConnectedActivity r){
    if(!_controller.canWrite)return const SizedBox.shrink();
    final agency=s.scope.kind==OperationsKind.wakala;
    final actions=<Widget>[];
    if(!agency&&r.state=='CREATED'&&r.checkoutUri!=null){
      actions.add(TextButton(onPressed:()async{
        final method=await _choose('Choose sample payer method',_methods);
        if(mounted&&method!=null)await _run(()=>_controller.chooseMethod(s,r,method));
      },child:const Text('Sample checkout')));
    }
    if(r.state=='AWAITING_PROVIDER'){
      for(final success in [true,false]){
        actions.add(TextButton(onPressed:()async{
          if(await _confirm(success?'Simulate confirmation':'Simulate failure',displayTzs(r.amountMinor))&&mounted){
            await _run(()=>_controller.simulateProvider(s,r,success));
          }
        },child:Text(success?'Confirm sample':'Fail sample')));
      }
    }
    if(agency&&r.kind=='CASH_OUT'&&r.state=='AWAITING_CASH_HANDOVER'){
      actions.add(TextButton(onPressed:()async{
        if(await _confirm('Record sample cash handover','Sample provider confirmation exists. Record synthetic cash handover of '+displayTzs(r.amountMinor))&&mounted){
          await _run(()=>_controller.handover(s,r));
        }
      },child:const Text('Record sample handover')));
    }
    if(!agency&&r.state=='SIMULATED_CONFIRMED'&&r.outcome=='AWAITING_SETTLEMENT'){
      for(final outcome in SampleFinancialOutcome.values){
        actions.add(TextButton(onPressed:()async{
          if(await _confirm('Simulate '+outcome.name,displayTzs(r.amountMinor)+' · full sample amount')&&mounted){
            await _run(()=>_controller.financialOutcome(s,r,outcome));
          }
        },child:Text(outcome==SampleFinancialOutcome.settled?'Sample settlement':'Sample refund')));
      }
    }
    return actions.isEmpty?const SizedBox.shrink():Wrap(spacing:8,children:actions);
  }
  Widget _snapshot(ConnectedSnapshot s)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(s.scope.displayName,style:Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height:4),
    Text('Server data retrieved '+DateFormat('dd MMM · HH:mm:ss').format(s.fetchedAt)),
    const SizedBox(height:16),
    SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(_kind(s.scope.kind)+' overview',style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),
      for(final entry in s.totals.entries)_amountRow(entry.key,entry.value),
      if(s.scope.kind==OperationsKind.wakala)
        const Text('Each provider has a separate sample float. The sum is not a spendable pooled balance.',style:TextStyle(color:SpColors.inkMuted,fontSize:12)),
    ])),
    if(s.cashCount!=null)...[
      const SizedBox(height:16),
      SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const SectionHeader(title:'Last recorded cash count'),
        Text(DateFormat('dd MMM yyyy HH:mm').format(s.cashCount!.recordedAt.toLocal())),
        _amountRow('Counted cash',s.cashCount!.countedMinor),
        _amountRow('Expected at count',s.cashCount!.expectedMinor),
        _amountRow('Difference',s.cashCount!.differenceMinor),
        const Text('Historical count, not a current balance adjustment.'),
      ])),
    ],
    const SizedBox(height:16),
    SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const SectionHeader(title:'Sample operations'),
      const SizedBox(height:8),
      FilledButton(onPressed:_controller.canWrite&&s.accounts.any((a)=>a.active)&&
        !(s.scope.kind==OperationsKind.wakala&&s.activity.any((r)=>r.agencyOpen))?()=>_create(s):null,
        child:Text(s.scope.kind==OperationsKind.wakala?'New sample operation':'Accept sample payment')),
      if(s.scope.kind==OperationsKind.wakala)...[
        const SizedBox(height:8),
        OutlinedButton(onPressed:_controller.canWrite&&!s.activity.any((r)=>r.agencyOpen)?()=>_cashCount(s):null,child:const Text('Record sample cash count')),
      ],
      const SizedBox(height:8),
      OutlinedButton(onPressed:_controller.canWrite?()=>_addAccount(s):null,child:const Text('Add sample account')),
    ])),
    const SizedBox(height:20),
    const SectionHeader(title:'Provider accounts'),
    const SizedBox(height:8),
    SpCard(child:Column(children:[
      if(s.accounts.isEmpty)const Text('No sample accounts registered for this workspace.'),
      for(final a in s.accounts)ListTile(
        contentPadding:EdgeInsets.zero,
        leading:const Icon(Icons.account_balance_wallet_outlined),
        title:Text(a.provider),
        subtitle:Text(a.reference+' · '+(a.active?'Sample active':'Disconnected')),
        trailing:a.floatMinor==null?null:Text(displayTzs(a.floatMinor!),style:moneyStyle(size:13)),
      ),
    ])),
    const SizedBox(height:20),
    const SectionHeader(title:'Recent server activity'),
    const SizedBox(height:8),
    const Text('Up to 100 latest server records · sample transactions only',style:TextStyle(color:SpColors.inkMuted,fontSize:12)),
    const SizedBox(height:8),
    SpCard(child:Column(children:[
      if(s.activity.isEmpty)const Text('No server activity yet.'),
      for(final r in s.activity)...[
        ListTile(
          contentPadding:EdgeInsets.zero,
          title:Text(r.kind.replaceAll('_',' ')+' · '+displayTzs(r.amountMinor)),
          subtitle:Text(r.description+'\n'+_status(r.state)+(r.outcome==null?'':' · '+_status(r.outcome!))),
          leading:const Icon(Icons.receipt_long_outlined),
        ),
        _recordActions(s,r),
        const Divider(),
      ],
    ])),
  ]);
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:_controller,builder:(context,_) {
    final s=_controller.snapshot;
    return GradientBackground(child:Scaffold(
      appBar:AppBar(title:const SurePesaLogo(onDark:true,size:24),actions:[
        if(widget.onSignOut!=null)IconButton(tooltip:'Sign out',onPressed:_controller.submitting?null:()async{
          final confirm=await _confirm('Sign out?','End this sample session. Any unresolved action must be reconciled after signing in again.');
          if(confirm&&mounted)widget.onSignOut!();
        },icon:const Icon(Icons.logout)),
        IconButton(tooltip:'Account & sessions',onPressed:_controller.loading||_controller.submitting?null:_devices,icon:const Icon(Icons.shield_outlined)),
        IconButton(tooltip:'Refresh server data',onPressed:_controller.loading||_controller.submitting?null:()=>_controller.load(),icon:const Icon(Icons.refresh)),
      ]),
      body:SafeArea(child:Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:650),
        child:ListView(padding:const EdgeInsets.all(16),children:[
          const Text('CONNECTED SANDBOX · No actual money or provider accounts',style:TextStyle(color:SpColors.warning,fontSize:12,fontWeight:FontWeight.w700)),
          const SizedBox(height:16),
          if(_controller.notice!=null)...[
            SpCard(child:Text(_controller.notice!,style:TextStyle(color:_controller.outcomeUncertain?SpColors.warning:SpColors.ink2))),
            const SizedBox(height:12),
          ],
          if(_controller.recovery!=null)...[
            SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              const Text('Review recovered sample action',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
              const SizedBox(height:8),
              const Text('Saved on the server. This receipt records the accepted instruction, not real provider confirmation. Review the current workspace below before continuing.'),
              const SizedBox(height:12),
              Text(_controller.recovery!.action.replaceAll('_',' ')),
              Text('Recorded state: '+_status(_controller.recovery!.state)),
              if(_controller.recovery!.amountMinor!=null)Text(displayTzs(_controller.recovery!.amountMinor!)),
              Text('Record: '+_controller.recovery!.recordId),
              Text('Recorded: '+DateFormat('dd MMM yyyy HH:mm:ss').format(_controller.recovery!.committedAt.toLocal())),
              const SizedBox(height:12),
              FilledButton(onPressed:_controller.canAcknowledge?()async{
                if(await _confirm('Review sample receipt','I have checked the recorded instruction and the current server activity. This does not confirm or send real money.')&&mounted){
                  await _run(_controller.acknowledgeReceipt);
                }
              }:null,child:const Text('Reviewed — continue')),
            ])),
            const SizedBox(height:12),
          ],
          if(_controller.outcomeUncertain)...[
            SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              const Text('Original sample action unresolved. New actions and workspace switching are blocked for this session.'),
              const SizedBox(height:8),
              OutlinedButton(onPressed:_controller.loading||_controller.submitting?null:()=>_controller.load(),child:const Text('Refresh original workspace')),
              const SizedBox(height:8),
              FilledButton(onPressed:_controller.canRetry?()=>_run(_controller.retryOriginal):null,child:const Text('Retry original sample action')),
              const SizedBox(height:8),
              const Text('Uncommitted request details are session-only. Committed financial actions are recovered from the server after sign-in.'),
            ])),
            const SizedBox(height:12),
          ],
          if(_controller.submitting)...[
            const LinearProgressIndicator(),
            const SizedBox(height:16),
            const Text('Submitting sample action. Do not repeat it.'),
          ]else if(_controller.loading)...[
            const LinearProgressIndicator(),
            const SizedBox(height:16),
            const Text('Retrieving authorized workspace records…'),
          ]else if(_controller.failure!=null)...[
            SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text(_failure(_controller.failure!),style:const TextStyle(color:SpColors.warning)),
              const SizedBox(height:16),
              FilledButton(onPressed:()=>_controller.load(),child:const Text('Refresh')),
            ])),
          ]else if(s==null&&!_controller.outcomeUncertain)...[
            const SpCard(child:Text('No authorized sandbox workspaces. Ask the test administrator to provision your sample workspace.')),
          ]else if(s!=null)...[
            if(_controller.scopes.length>1)...[
              Wrap(spacing:8,runSpacing:8,children:[
                for(final scope in _controller.scopes)ChoiceChip(
                  label:Text(_kind(scope.kind)),
                  selected:scope.id==s.scope.id,
                  onSelected:_controller.outcomeUncertain||_controller.recovery!=null?null:(value){if(value&&scope.id!=s.scope.id)_controller.load(workspaceId:scope.id);},
                ),
              ]),
              const SizedBox(height:16),
            ],
            _snapshot(s),
          ],
        ]),
      ))),
    ));
  });
}
