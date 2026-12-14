import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'api.dart';
import 'connected_dashboard.dart';

/// Only constructed with an API from a trusted, identity-bound sandbox session.
/// The default app remains the local sample preview until identity is configured.
class ConnectedOperationsDashboard extends StatefulWidget {
  const ConnectedOperationsDashboard({super.key,required this.api});
  final OperationsApi api;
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
    const Text('Up to 100 latest records · read-only · sample transactions only',style:TextStyle(color:SpColors.inkMuted,fontSize:12)),
    const SizedBox(height:8),
    SpCard(child:Column(children:[
      if(s.activity.isEmpty)const Text('No server activity yet.'),
      for(final r in s.activity)ListTile(
        contentPadding:EdgeInsets.zero,
        title:Text(r.kind.replaceAll('_',' ')+' · '+displayTzs(r.amountMinor)),
        subtitle:Text(r.description+'\n'+_status(r.state)+(r.outcome==null?'':' · '+_status(r.outcome!))),
        leading:const Icon(Icons.receipt_long_outlined),
      ),
    ])),
  ]);
  @override
  Widget build(BuildContext context)=>ListenableBuilder(listenable:_controller,builder:(context,_) {
    final s=_controller.snapshot;
    return GradientBackground(child:Scaffold(
      appBar:AppBar(title:const SurePesaLogo(onDark:true,size:24),actions:[
        IconButton(tooltip:'Refresh server data',onPressed:_controller.loading?null:()=>_controller.load(),icon:const Icon(Icons.refresh)),
      ]),
      body:SafeArea(child:Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:650),
        child:ListView(padding:const EdgeInsets.all(16),children:[
          const Text('CONNECTED SANDBOX · READ ONLY · No actual money or provider accounts',style:TextStyle(color:SpColors.warning,fontSize:12,fontWeight:FontWeight.w700)),
          const SizedBox(height:16),
          if(_controller.loading)...[
            const LinearProgressIndicator(),
            const SizedBox(height:16),
            const Text('Retrieving authorized workspace records…'),
          ]else if(_controller.failure!=null)...[
            SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text(_failure(_controller.failure!),style:const TextStyle(color:SpColors.warning)),
              const SizedBox(height:16),
              FilledButton(onPressed:()=>_controller.load(),child:const Text('Refresh')),
            ])),
          ]else if(s==null)...[
            const SpCard(child:Text('No authorized sandbox workspaces. Ask the test administrator to provision your sample workspace.')),
          ]else...[
            if(_controller.scopes.length>1)...[
              Wrap(spacing:8,runSpacing:8,children:[
                for(final scope in _controller.scopes)ChoiceChip(
                  label:Text(_kind(scope.kind)),
                  selected:scope.id==s.scope.id,
                  onSelected:(value){if(value&&scope.id!=s.scope.id)_controller.load(workspaceId:scope.id);},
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
