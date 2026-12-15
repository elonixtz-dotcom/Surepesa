import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'preview.dart';
import 'connectivity.dart';
import 'provider_connection.dart';
import 'provider_connection_ui.dart';
import 'provider_mark.dart';
import 'workspace_insights.dart';
import 'agency_applications.dart';
import 'agency_applications_ui.dart';
import 'agency_network.dart';
import 'agency_network_ui.dart';
import 'commission_reporting_ui.dart';
import '../widgets/prism_journey.dart';
import '../widgets/privacy_cover.dart';

String _money(int value) => 'TZS ${NumberFormat.decimalPattern('en_US').format(value)}';
String _status(PreviewEntry e) => switch(e.status) {
  PreviewStatus.created => 'Awaiting sample customer',
  PreviewStatus.pending => 'Awaiting sample provider confirmation',
  PreviewStatus.confirmed => 'Sample confirmed - cash not handed over',
  PreviewStatus.completed => 'Sample completed',
  PreviewStatus.failed => 'Sample failed',
};

class OperationsWorkspace extends StatefulWidget {
  const OperationsWorkspace({super.key,required this.workspace,this.initialAgencyAccounts,this.initialBusinessAccounts,
    this.initialAgencyLinks,this.initialBusinessLinks,this.initialAgencyPreview,this.agencyApplications,this.initialEnvironment=SampleEnvironment.withBundle});
  final WorkspaceType workspace;
  final Set<String>? initialAgencyAccounts,initialBusinessAccounts;
  final Map<String,SampleProviderSnapshot>? initialAgencyLinks,initialBusinessLinks;
  final SampleEnvironment initialEnvironment;
  final OperationsPreview? initialAgencyPreview;
  final AgencyApplications? agencyApplications;
  @override
  State<OperationsWorkspace> createState() => _OperationsWorkspaceState();
}

class _OperationsWorkspaceState extends State<OperationsWorkspace> {
  late final _network=AgencyNetwork(widget.initialAgencyPreview??OperationsPreview(),widget.agencyApplications??AgencyApplications());
  OperationsPreview get agency=>_network.active.scope;
  AgencyApplications get applications=>_network.active.applications;
  final business=OperationsPreview(wakala:false);
  late bool wakala=widget.workspace!=WorkspaceType.business;
  @override
  void initState(){
    super.initState();
    // Restore already verified local snapshots, not a new provider authorization.
    agency.environment=SampleEnvironment.withBundle;
    _initializeLinks(agency,widget.initialAgencyAccounts,widget.initialAgencyLinks);
    _initializeLinks(business,widget.initialBusinessAccounts,widget.initialBusinessLinks);
    agency.environment=widget.initialEnvironment;
    business.environment=widget.initialEnvironment;
  }
  void _initializeLinks(OperationsPreview scope,Set<String>? legacyIds,Map<String,SampleProviderSnapshot>? links){
    for(final a in scope.accounts){
      if(links!=null){
        a.connected=false;
        final snapshot=links[a.id];
        if(snapshot!=null)scope.connectVerifiedSample(a.id,snapshot);
      }else if(legacyIds!=null){a.connected=legacyIds.contains(a.id);}
    }
  }
  OperationsPreview get data=>wakala?agency:business;
  int tab=0;
  bool onlyOpen=false;
  String? _focusedAccountId;
  _TestOutcome _testOutcome=_TestOutcome.approved;
  bool _submitting=false;
  bool _private=false;
  void _togglePrivacy()=>setState(()=>_private=!_private);
  String _displayMoney(int value)=>_private?'••••••':_money(value);
  String _accountLabel(SampleAccount a)=>_private?'Account ${data.accounts.indexOf(a)+1}':a.label;
  SampleAccount? get focused=>data.connected.where((a)=>a.id==_focusedAccountId).firstOrNull;
  Iterable<PreviewEntry> get scopedEntries=>data.entries.where((e)=>focused==null||e.accountId==focused!.id);
  void _selectTab(int value)=>setState((){tab=value;if(value>=2)_focusedAccountId=null;});
  void _focusAccount(SampleAccount a)=>setState((){_focusedAccountId=a.id;tab=0;onlyOpen=false;});
  bool get online=>data.online;
  bool get dataAvailable=>data.dataAvailable;
  void _setConnectivity(SampleEnvironment value)=>setState((){_network.setEnvironment(value);business.environment=value;});
  Future<void> _openNetwork()async{
    if(!wakala||_submitting)return;
    final selected=await openAgencyNetwork(context,network:_network,hidden:_private);
    if(!mounted)return;
    setState((){
      if(selected!=null){_network.select(selected);tab=0;onlyOpen=false;_focusedAccountId=null;}
    });
  }
  Future<void> _testControls()async{
    await showModalBottomSheet<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>
      SafeArea(child:Padding(padding:const EdgeInsets.fromLTRB(20,0,20,20),child:Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Preview controls',style:Theme.of(ctx).textTheme.titleLarge),
          const Text('Synthetic data only. No real provider requests or SMS.'),
          const SizedBox(height:12),
          DropdownButtonFormField<SampleEnvironment>(initialValue:data.environment,isExpanded:true,
            decoration:const InputDecoration(labelText:'Network environment'),
            items:SampleEnvironment.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
            onChanged:(v){if(v!=null){_setConnectivity(v);refresh((){});}}),
          const SizedBox(height:12),
          Text(data.environment.description,style:const TextStyle(fontSize:12)),
          const SizedBox(height:12),
          DropdownButtonFormField<_TestOutcome>(initialValue:_testOutcome,isExpanded:true,
            decoration:const InputDecoration(labelText:'Next agency provider response'),
            items:_TestOutcome.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
            onChanged:(v){if(v!=null){setState(()=>_testOutcome=v);refresh((){});}}),
          const SizedBox(height:12),
          FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Done')),
        ])))));
  }
  Future<void> _safety() async {
    if (_submitting) return;
    final scope = data;
    final recoveryAccounts = scope.accounts.where(
      (account) => account.connected || account.recoveryPending,
    ).toList();
    final recover = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Account & device safety'),
      content:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
        if(scope.wakala)...[
          const Text('If your phone is lost, contact authorized support to revoke the lost device session and verify your identity on a replacement device.'),
          const SizedBox(height:12),const Text('Never share a provider PIN.'),
          const SizedBox(height:12),
          const Text('The sample recovery uses a test provider approval on an existing account.'),
          if(!scope.dataAvailable)const Text('A data route is required for sample recovery.'),
          if(recoveryAccounts.isEmpty)const Text('Connect a sample account in this outlet first.'),
        ] else ...[
          const Text('If your phone is lost, contact the authorized service support to revoke the lost device session, verify your identity on a replacement device and restore access to your verified workspace.'),
          const SizedBox(height:12),const Text('Never share a provider PIN. Provider account access and device sessions must be revoked through their authorized processes.'),
          const SizedBox(height:12),const Text('Preview only: real authentication, device revocation and account restoration are not connected. No live account can be recovered here.'),
        ],
      ])),actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Close')),
        if(scope.wakala)FilledButton(
          onPressed:scope.dataAvailable&&recoveryAccounts.isNotEmpty?()=>Navigator.pop(ctx,true):null,
          child:const Text('Try sample recovery')),
      ],
    ));
    if(!mounted||recover!=true)return;
    final account=await showDialog<SampleAccount>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('Choose an account to recover'),
      children:[for(final account in recoveryAccounts)SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,account),
        child:ListTile(contentPadding:EdgeInsets.zero,leading:ProviderMark(account.provider),
          title:Text(account.provider),subtitle:Text(_accountLabel(account)),
          trailing:account.recoveryPending?const Icon(Icons.pending_outlined,semanticLabel:'Recovery pending'):null),
      )],
    ));
    if(!mounted||account==null)return;
    if(!account.recoveryPending){
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Suspend sample access?'),
        content:const Text('This test account will be paused until you authorize it again. Its saved activity and balances are kept.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Suspend and verify'))],
      ));
      if(!mounted||confirmed!=true)return;
      try {
        setState(() {
          scope.beginSampleRecovery(account.id);
          if(_focusedAccountId==account.id)_focusedAccountId=null;
        });
      } on StateError catch(e) {
        _message(e.message.toString());
        return;
      }
    }
    await _connectExisting(account);
  }
  Future<void> _cashCount() async {
    final scope=data;
    final form=GlobalKey<FormState>();
    final controller=TextEditingController();
    final amount=await showDialog<int>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Record sample cash count'),
      content:Form(key:form,child:TextFormField(controller:controller,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],decoration:const InputDecoration(labelText:'Physical cash counted (TZS)'),validator:(v){final n=int.tryParse(v??'');return n==null||n<0||n>1000000000?'Enter a valid cash amount':null;})),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(ctx,int.parse(controller.text));},child:const Text('Compare'))],
    ));
    controller.dispose();
    if(mounted&&amount!=null)_mutate(()=>scope.recordCashCount(amount));
  }
  Future<void> _refund(PreviewEntry e) async {
    final scope=data;
    final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Simulate full refund?'),content:Text('Refund ${_money(e.amount)} for ${e.reference}. No money moves. Only unsettled sample payments are eligible.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Simulate refund'))]));
    if(mounted&&approved==true)_mutate(()=>scope.refundSample(e));
  }
  static const icons=<Service,IconData>{
    Service.cashIn:Icons.south_west_rounded,Service.cashOut:Icons.north_east_rounded,
    Service.send:Icons.send_rounded,Service.electricity:Icons.bolt_rounded,
    Service.school:Icons.school_rounded,Service.bill:Icons.receipt_long_rounded,
    Service.airtime:Icons.phone_android_rounded,Service.refill:Icons.account_balance_wallet_rounded,
    Service.collection:Icons.payments_rounded,Service.qr:Icons.qr_code_rounded,Service.external:Icons.call_received_rounded,
  };
  List<Service> get services=>wakala
    ? const [Service.cashIn,Service.cashOut,Service.send,Service.electricity,Service.school,Service.bill,Service.airtime,Service.refill]
    : const [Service.collection,Service.qr,Service.external];

  void _message(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));
  void _mutate(VoidCallback work) {
    try {setState(work);} catch(e){_message(e.toString());}
  }
  Future<void> _open(Service service,{String? preferred}) async {
    final scope=data;
    if(_submitting)return;
    if(!scope.supports(service)){_message('Service unavailable on this route.');return;}
    if(preferred!=null&&!scope.canUseAccount(scope.account(preferred),service)){
      _message('This account or route is not eligible for the service.');return;
    }
    if(focused!=null&&!scope.canUseAccount(focused!,service)){
      _message('This account or route is not eligible for the service.');return;
    }
    if ((scope.wakala && scope.unresolved) || !scope.connected.any((a)=>scope.canUseAccount(a,service))) {
      _message('Resolve pending activity or connect an eligible provider first.');
      return;
    }
    final random=Random.secure();
    final requestKey=List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
    final result=await Navigator.of(context).push<_Draft>(MaterialPageRoute(
      builder:(_)=>_OperationForm(service:service,data:scope,preferred:preferred??focused?.id,hideBalances:_private)));
    if(!mounted||result==null||_submitting)return;
    PreviewEntry? entry;
    try{
      setState((){
        _submitting=true;
        if(service==Service.external){
          if(!scope.recordExternalSample(result.accountId,result.amount,result.reference)){
            throw StateError('This provider reference was already recorded.');
          }
          entry=scope.entries.first;
        }else{
          entry=scope.start(service,result.accountId,result.amount,result.reference,
            payerMethod:result.method,requestKey:requestKey,customerRef:result.customerRef);
        }
      });
      final record=entry!;
      if(scope.wakala){
        // The only automatic resolution is this explicit, local test fixture.
        // A real provider will answer asynchronously; no timeout is success.
        final response=_testOutcome;
        final finished=await showDialog<bool>(context:context,barrierDismissible:false,
          builder:(_)=>_ProviderProcessing(provider:record.provider));
        if(!mounted)return;
        if(finished==true&&response!=_TestOutcome.pending){
          setState(()=>scope.resolve(record,response==_TestOutcome.approved));
        }
        if(record.status==PreviewStatus.confirmed){
          final handover=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
            title:const Text('Cash handover'),
            content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Icon(Icons.check_circle_outline,color:SpColors.positive,size:40),
              const SizedBox(height:10),Text(_money(record.amount),style:moneyStyle(size:28)),
              const Text('Test provider confirmed. Hand over cash only after a real provider confirms.'),
              const SizedBox(height:8),const Text('Record handover in this preview?'),
            ]),
            actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Later')),
              FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Record handover'))]));
          if(!mounted)return;
          if(handover==true)setState(()=>scope.recordCash(record));
        }
        if(mounted)_receipt(record);
      }else{
        setState((){tab=1;onlyOpen=false;});
        if(service==Service.external)_receipt(record);
        else _message('Payment request created.');
      }
    }catch(e){if(mounted){_message(e.toString());if(entry!=null)setState(()=>tab=1);}}
    finally{if(mounted)setState(()=>_submitting=false);}
  }

  Future<void> _openApplications()async{
    if(!wakala||_submitting)return;
    await openAgencyApplications(context,scope:agency,store:applications);
    if(mounted)setState((){});
  }
  Future<void> _addAccount() async {
    final scope=data;
    final provider=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('Connect a provider'),
      children:OperationsPreview.providers.where((p)=>!scope.wakala||p!='Selcom').map((p)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,p),child:Row(children:[ProviderMark(p),const SizedBox(width:10),Expanded(child:Text(p))]))).toList(),
    ));
    if(!mounted||provider==null)return;
    try{
      final candidate=scope.sampleAccountCandidate(provider);
      final snapshot=await showSampleProviderConnection(context,
        fixture:scope.providerFixture(candidate),channel:()=>scope.channel);
      if(mounted&&snapshot!=null)_mutate(()=>scope.addVerifiedSampleAccount(snapshot));
    }catch(e){if(mounted)_message(e.toString());}
  }
  Future<void> _connectExisting(SampleAccount account)async{
    final scope=data;
    final recovering=account.recoveryPending;
    final result=await showSampleProviderConnection(context,
      fixture:scope.providerFixture(account),channel:()=>scope.channel,
      recovery:recovering,hideFinancialDetails:_private&&scope.wakala);
    if(mounted&&result!=null){
      _mutate((){
        scope.connectVerifiedSample(account.id,result);
        if(recovering)_message('Sample account restored');
      });
    }
  }
  void _providerDetails(SampleAccount account){
    final snapshot=account.providerSnapshot;
    if(snapshot==null)return;
    if(_private){_message('Show financial details to view the account profile.');return;}
    showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(account.provider+' · existing account'),
      content:SingleChildScrollView(child:SampleProviderDetails(snapshot:snapshot)),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
    ));
  }

  Future<void> _checkout(PreviewEntry e) async {
    final scope=data;
    final method=await showModalBottomSheet<String>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(
      child:SingleChildScrollView(padding:const EdgeInsets.all(20),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
          const SurePesaLogo(size:24),const SizedBox(height:12),
          Text(scope.dataAvailable?'SAMPLE CUSTOMER CHECKOUT':'USSD SAMPLE CUSTOMER MENU'),
          Text(_money(e.amount),style:moneyStyle(size:30)),
          Text('Receiving account: ${scope.account(e.accountId).label} · ${e.provider}'),
          const SizedBox(height:12),
          const Text('Select how the customer pays. No real QR or USSD request will be sent.'),
          ...scope.availablePayerMethods.map((m)=>ListTile(title:Text(m),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.pop(ctx,m))),
        ]))));
    if(mounted&&method!=null)_mutate(()=>scope.beginCheckout(e,method));
  }

  void _receipt(PreviewEntry e) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_TransactionReceipt(
      entry:e,accountLabel:data.account(e.accountId).label)));
  }

  @override
  Widget build(BuildContext context)=>Scaffold(
    backgroundColor:SpColors.ground,
    appBar:AppBar(toolbarHeight:50,title:const SurePesaLogo(onDark:true,size:24),actions:[
      IconButton(tooltip:'Preview controls · '+(data.channel?.label??'No network'),onPressed:_submitting?null:_testControls,
        icon:Icon(online?Icons.signal_cellular_alt_rounded:Icons.signal_cellular_off)),
      IconButton(tooltip:'Activity inbox',onPressed:()=>_selectTab(1),icon:const Icon(Icons.notifications_none_rounded)),
      PopupMenuButton<String>(onSelected:(v){
        if(v=='safety')_safety();
        if(v=='test')_testControls();
        if(v=='privacy')_togglePrivacy();
        if(v=='network')_openNetwork();
      },itemBuilder:(_)=>[
        if(wakala)const PopupMenuItem(value:'network',child:Text('Outlets & team')),
        PopupMenuItem(value:'privacy',child:Row(children:[Icon(_private?Icons.visibility_outlined:Icons.visibility_off_outlined,size:19),const SizedBox(width:10),Flexible(child:Text(_private?'Show financial details':'Hide financial details'))])),
        const PopupMenuItem(value:'safety',child:Text('Account & device safety')),
        const PopupMenuItem(value:'test',child:Text('Preview controls')),
      ]),
    ]),
    body:SafeArea(top:false,child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),
      child:ListView(key:ValueKey((wakala,tab,_focusedAccountId,wakala?_network.active.id:'BUSINESS')),padding:const EdgeInsets.fromLTRB(14,12,14,16),children:[
        if(widget.workspace==WorkspaceType.both&&tab==0)...[
          SegmentedButton<bool>(segments:const [
            ButtonSegment(value:true,label:Text('Wakala')),
            ButtonSegment(value:false,label:Text('Business')),
          ],selected:{wakala},onSelectionChanged:_submitting?null:(v)=>setState((){
            wakala=v.first;tab=0;onlyOpen=false;_focusedAccountId=null;})),
          const SizedBox(height:10),
        ],
        if(wakala&&_network.outlets.length>1)Padding(padding:const EdgeInsets.only(bottom:8),child:Material(
          color:Colors.white,borderRadius:BorderRadius.circular(12),child:InkWell(borderRadius:BorderRadius.circular(12),
            onTap:_submitting?null:_openNetwork,child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:9),child:Row(children:[
              const Icon(Icons.storefront_outlined,color:SpColors.teal,size:20),const SizedBox(width:8),
              Expanded(child:Text(_network.active.name,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w700))),
              Text(_network.outlets.length.toString()+' outlets',style:const TextStyle(fontSize:11,color:SpColors.ink2)),
              const SizedBox(width:6),const Icon(Icons.unfold_more_rounded,size:17,color:SpColors.inkMuted),
            ]))))),
        if(_private&&tab!=0)Padding(padding:const EdgeInsets.only(bottom:8),child:Row(children:[
          const Icon(Icons.visibility_off_outlined,size:17,color:SpColors.ink2),const SizedBox(width:7),
          const Expanded(child:Text('Financial details hidden',style:TextStyle(fontSize:12,color:SpColors.ink2))),
          TextButton(onPressed:_togglePrivacy,child:const Text('Show')),
        ])),
        if(!online)const Padding(padding:EdgeInsets.only(bottom:8),
          child:InfoNotice(text:'No network · Transactions paused',tone:PillTone.warning)),
        if(tab==0)..._home(),
        if(tab==1)..._activity(),
        if(tab==2)..._connections(),
        if(tab==3)..._reports(),
      ])))),
    bottomNavigationBar:NavigationBar(height:64,selectedIndex:tab,onDestinationSelected:_submitting?null:_selectTab,
      backgroundColor:Colors.white,indicatorColor:SpColors.mint,
      destinations:const [
        NavigationDestination(icon:Icon(Icons.home_outlined),selectedIcon:Icon(Icons.home_rounded),label:'Home'),
        NavigationDestination(icon:Icon(Icons.receipt_long_outlined),label:'Activity'),
        NavigationDestination(icon:Icon(Icons.account_balance_wallet_outlined),label:'Accounts'),
        NavigationDestination(icon:Icon(Icons.bar_chart_rounded),label:'Reports'),
      ]),
  );

  Widget _heading(String title)=>Padding(padding:const EdgeInsets.fromLTRB(0,14,0,6),
    child:Text(title,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w800)));
  Widget _panel(Widget child,{EdgeInsetsGeometry padding=const EdgeInsets.all(12),VoidCallback? onTap})=>
    Material(color:Colors.white,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14),
      side:const BorderSide(color:SpColors.line)),clipBehavior:Clip.antiAlias,
      child:InkWell(onTap:onTap,child:Padding(padding:padding,child:child)));
  Widget _accountTile(SampleAccount a,{bool toggle=false})=>Padding(padding:const EdgeInsets.only(bottom:6),
    child:_panel(Row(children:[
      ProviderMark(a.provider),const SizedBox(width:10),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(a.provider,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:13)),
        Text(_accountLabel(a),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:SpColors.ink2)),
        if(!_private&&wakala&&a.connected&&a.balance<100000)const Text('Low float',style:TextStyle(color:SpColors.warning,fontSize:10)),
      ])),
      if(toggle)TextButton(onPressed:!dataAvailable?null:a.connected?()=>_mutate(()=>data.setConnected(a.id,false)):()=>_connectExisting(a),
        child:Text(a.connected?'Disconnect':a.recoveryPending?'Restore':data.requiresBankDevice(a)?'Register':'Connect',style:const TextStyle(fontSize:12)))
      else ...[Text(_displayMoney(wakala?a.balance:data.collectionFor(a.id)),style:moneyStyle(size:12)),
        const SizedBox(width:3),const Icon(Icons.chevron_right,size:17,color:SpColors.inkMuted)],
    ]),padding:const EdgeInsets.symmetric(horizontal:10,vertical:10),
      onTap:a.connected?()=>_focusAccount(a):toggle&&dataAvailable?()=>_connectExisting(a):null));
  Widget _accountStrip()=>SizedBox(height:88,child:ListView.separated(scrollDirection:Axis.horizontal,
    itemCount:data.connected.length,separatorBuilder:(_,__)=>const SizedBox(width:8),
    itemBuilder:(_,i){final a=data.connected.elementAt(i);return SizedBox(width:136,child:_panel(
      Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[
        Row(children:[ProviderMark(a.provider,width:48,height:28),const Spacer(),const Icon(Icons.chevron_right,size:16,color:SpColors.inkMuted)]),
        const SizedBox(height:5),
        Text(a.provider,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:SpColors.ink2)),
        FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,
          child:Text(_displayMoney(wakala?a.balance:data.collectionFor(a.id)),style:moneyStyle(size:14))),
      ]),padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),onTap:()=>_focusAccount(a)));}));
  void _floatDetails(){
    if(_private)return;
    final slices=floatSlices(data);
    showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(
      child:ConstrainedBox(constraints:BoxConstraints(maxHeight:MediaQuery.of(ctx).size.height*.78),
        child:ListView(shrinkWrap:true,padding:const EdgeInsets.all(18),children:[
          Text('Electronic float',style:Theme.of(ctx).textTheme.titleLarge),
          Text(_money(data.totalFloat),style:moneyStyle(size:28)),
          const SizedBox(height:12),
          for(final s in slices)ListTile(contentPadding:EdgeInsets.zero,leading:ProviderMark(s.account.provider),
            title:Text(s.account.provider),subtitle:Text(s.account.label),
            trailing:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.end,children:[
              Text(_money(s.account.balance),style:moneyStyle(size:13)),
              Text((s.fraction*100).toStringAsFixed(1)+'%',style:const TextStyle(fontSize:11)),
            ]),onTap:(){Navigator.pop(ctx);_focusAccount(s.account);}),
          const Text('Independent provider balances · not pooled funds.',style:TextStyle(fontSize:12,color:SpColors.ink2)),
        ]))));
  }
  Widget _balanceCard(SampleAccount? account){
    // Remove sensitive widgets synchronously; animate only the opaque cover.
    if(_private)return PrivateBalanceCover(onReveal:_togglePrivacy);
    final slices=wakala&&account==null?floatSlices(data):<FloatSlice>[];
    final accent=account==null?SpColors.teal:providerAccent(account.provider);
    return Container(
      padding:const EdgeInsets.fromLTRB(15,13,15,13),
      decoration:BoxDecoration(color:SpColors.night,borderRadius:BorderRadius.circular(16)),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Expanded(child:Text(wakala?(account==null?'Total electronic float':'Available float'):'Confirmed collections',
            style:const TextStyle(color:SpColors.onNightSoft,fontSize:12))),
          if(wakala&&account==null)IconButton(tooltip:'Float breakdown',onPressed:_floatDetails,
            constraints:const BoxConstraints.tightFor(width:44,height:40),padding:EdgeInsets.zero,
            icon:const Icon(Icons.bar_chart_rounded,color:Colors.white,size:21)),
          if(account!=null)ProviderMark(account.provider,width:52,height:30),
          IconButton(tooltip:'Hide financial details',onPressed:_togglePrivacy,
            constraints:const BoxConstraints.tightFor(width:44,height:44),padding:EdgeInsets.zero,
            icon:const Icon(Icons.visibility_off_outlined,color:Colors.white,size:21)),
        ]),
        Text(_money(wakala?(account?.balance??data.totalFloat):(account==null?data.collected:data.collectionFor(account.id))),
          style:moneyStyle(size:27,color:Colors.white)),
        if(slices.isNotEmpty)...[
          const SizedBox(height:12),FloatDistributionBar(slices:slices),const SizedBox(height:8),
          for(final s in slices.take(3))InkWell(onTap:()=>_focusAccount(s.account),child:Padding(
            padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[
              Container(width:7,height:7,decoration:BoxDecoration(shape:BoxShape.circle,color:providerAccent(s.account.provider))),
              const SizedBox(width:7),
              Expanded(child:Text(s.account.provider+' · '+s.account.label.split(' ').last,
                maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:11))),
              Text(_money(s.account.balance),style:moneyStyle(size:11,color:Colors.white)),
              const SizedBox(width:6),Text((s.fraction*100).toStringAsFixed(1)+'%',style:const TextStyle(color:SpColors.onNightSoft,fontSize:10)),
            ]))),
          if(slices.length>3)TextButton(onPressed:_floatDetails,child:Text('All '+slices.length.toString()+' accounts',style:const TextStyle(color:Colors.white))),
        ],
        if(wakala&&account==null)...[
          const Divider(color:Color(0x30FFFFFF),height:19),
          Row(children:[const Expanded(child:Text('Physical cash',style:TextStyle(color:SpColors.onNightSoft,fontSize:12))),
            Text(_money(data.cash),style:moneyStyle(size:13,color:Colors.white))]),
        ],
        if(account!=null)...[
          const SizedBox(height:8),
          Container(height:3,width:52,decoration:BoxDecoration(color:accent,borderRadius:BorderRadius.circular(3))),
          const SizedBox(height:6),Text(account.label,style:const TextStyle(color:SpColors.onNightSoft,fontSize:12)),
        ],
      ]));
  }
  Widget _activityChart(){
    if(_private)return _panel(const Row(children:[Icon(Icons.visibility_off_outlined,size:18,color:SpColors.ink2),SizedBox(width:9),Expanded(child:Text('Transaction chart hidden',style:TextStyle(fontSize:13,color:SpColors.ink2)))]));
    final counts=activityCounts(scopedEntries);
    final completed=counts[PreviewStatus.completed]!;
    final failed=counts[PreviewStatus.failed]!;
    final open=counts[PreviewStatus.created]!+counts[PreviewStatus.pending]!+counts[PreviewStatus.confirmed]!;
    final total=completed+failed+open;
    return _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Transaction outcomes',style:TextStyle(fontWeight:FontWeight.w800,fontSize:14)),
      const SizedBox(height:5),
      const Text('Current session',style:TextStyle(color:SpColors.ink2,fontSize:11)),
      if(total==0)const Padding(padding:EdgeInsets.only(top:10),child:Text('No transactions to chart yet.',style:TextStyle(color:SpColors.ink2,fontSize:12)))
      else ...[
        const SizedBox(height:12),
        for(final r in [('Completed',completed,SpColors.positive),('Open',open,SpColors.warning),('Failed',failed,SpColors.negative)])...[
          Row(children:[Expanded(child:Text(r.$1,style:const TextStyle(fontSize:12))),Text(r.$2.toString(),style:moneyStyle(size:12))]),
          const SizedBox(height:4),
          ClipRRect(borderRadius:BorderRadius.circular(5),child:LinearProgressIndicator(value:r.$2/total,minHeight:6,
            color:r.$3,backgroundColor:SpColors.line)),
          const SizedBox(height:9),
        ],
      ],
    ]));
  }
  bool _serviceAvailable(Service s)=>data.supports(s)&&
    (focused!=null?data.canUseAccount(focused!,s):data.connected.any((a)=>data.canUseAccount(a,s)));
  Widget _quickGrid()=>LayoutBuilder(builder:(context,box){
    final cols=box.maxWidth>=280?4:3;
    final width=(box.maxWidth-(cols-1)*6)/cols;
    return Wrap(spacing:6,runSpacing:7,children:services.map((s)=>SizedBox(width:width,child:Material(
      color:Colors.transparent,child:InkWell(borderRadius:BorderRadius.circular(12),
        onTap:!_submitting&&_serviceAvailable(s)?()=>_open(s):null,
        child:Padding(padding:const EdgeInsets.symmetric(vertical:7,horizontal:2),child:Column(children:[
          Container(width:42,height:42,alignment:Alignment.center,
            decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(12),border:Border.all(color:SpColors.line)),
            child:Icon(icons[s],size:23,color:_serviceAvailable(s)?(focused==null?SpColors.teal:Color.alphaBlend(providerAccent(focused!.provider).withValues(alpha:.55),SpColors.ink)):SpColors.inkMuted)),
          const SizedBox(height:5),
          Text(s.label,textAlign:TextAlign.center,maxLines:2,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700)),
        ]))))) ).toList());
  });
  List<Widget> _home(){
    final account=focused;
    final recent=scopedEntries.take(2).toList();
    return [
      if(account!=null)Row(children:[
        IconButton(tooltip:'All accounts',onPressed:()=>setState(()=>_focusedAccountId=null),icon:const Icon(Icons.arrow_back_rounded)),
        ProviderMark(account.provider,width:54,height:34),
        const SizedBox(width:8),Expanded(child:Text(account.provider,style:Theme.of(context).textTheme.titleLarge)),
        if(!_private&&account.providerSnapshot!=null)IconButton(tooltip:'Account details',onPressed:()=>_providerDetails(account),icon:const Icon(Icons.info_outline)),
      ])else Padding(padding:const EdgeInsets.only(bottom:8),child:Text(wakala?'Wakala':'Business',style:Theme.of(context).textTheme.titleLarge)),
      _balanceCard(account),
      if(account!=null&&data.requiresBankDevice(account))Padding(padding:const EdgeInsets.only(top:8),child:Text(
        account.providerSnapshot?.bankDeviceActivated==true?'Test phone registered · cardless agency services':'Bank phone registration required',
        style:const TextStyle(color:SpColors.ink2,fontSize:12))),
      _heading(wakala?'Quick services':'Accept payments'),
      _quickGrid(),
      if(account==null&&!wakala)...[
        SectionHeader(title:'Receiving accounts',action:'Manage',onAction:()=>_selectTab(2)),
        if(data.connected.isNotEmpty)_accountStrip()
        else _panel(Row(children:[const Expanded(child:Text('Connect your first provider')),TextButton(onPressed:()=>_selectTab(2),child:const Text('Connect'))])),
      ],
      if(account==null&&wakala)SectionHeader(title:'Provider accounts',action:'Manage',onAction:()=>_selectTab(2)),
      if(account==null&&wakala&&_private&&data.connected.isNotEmpty)_accountStrip(),
      if(account==null&&wakala&&data.connected.isEmpty)_panel(Row(children:[const Expanded(child:Text('Apply or connect an agency account')),TextButton(onPressed:()=>_selectTab(2),child:const Text('Accounts'))])),
      SectionHeader(title:account==null?'Recent activity':'Provider activity',action:'See all',onAction:()=>_selectTab(1)),
      if(recent.isEmpty)_panel(const Text('No activity yet.',style:TextStyle(color:SpColors.ink2,fontSize:13))),
      for(final e in recent)_entryCard(e,compact:true),
    ];
  }

  List<Widget> _activity()=>[
    Row(children:[
      Expanded(child:Text(focused==null?'Activity':focused!.provider+' activity',style:Theme.of(context).textTheme.titleLarge)),
      if(focused!=null)TextButton(onPressed:()=>setState(()=>_focusedAccountId=null),child:const Text('All')),
    ]),
    if(focused!=null)...[_activityChart(),const SizedBox(height:6)],
    if(focused==null&&!_private)Text(data.pendingCount.toString()+' open · '+data.completedCount.toString()+' completed',
      style:const TextStyle(color:SpColors.ink2,fontSize:12)),
    SwitchListTile(contentPadding:EdgeInsets.zero,dense:true,title:const Text('Open only'),value:onlyOpen,onChanged:(v)=>setState(()=>onlyOpen=v)),
    if(scopedEntries.where((e)=>!onlyOpen||e.open).isEmpty)_panel(const Text('No matching records.')),
    ...scopedEntries.where((e)=>!onlyOpen||e.open).map(_entryCard),
  ];

  Widget _entryCard(PreviewEntry e,{bool compact=false})=>Padding(padding:const EdgeInsets.only(bottom:6),child:_panel(Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(e.service.label,style:const TextStyle(fontWeight:FontWeight.w800))),Text(_displayMoney(e.amount),style:moneyStyle())]),
      const SizedBox(height:4),Text(e.provider+' · '+_accountLabel(data.account(e.accountId)),style:const TextStyle(fontSize:11,color:SpColors.ink2)),
      if(!compact&&!_private)Text(e.id+' · '+e.reference,style:const TextStyle(fontSize:11,color:SpColors.ink2)),
      const SizedBox(height:6),Text(_status(e),style:TextStyle(color:e.status==PreviewStatus.failed?SpColors.negative:e.open?SpColors.warning:SpColors.positive)),
      if(compact&&e.open)TextButton(onPressed:()=>_selectTab(1),child:const Text('Continue')),
      if(!compact&&e.status==PreviewStatus.created)...[
        const SizedBox(height:12),FilledButton(onPressed:data.supports(e.service)?()=>_checkout(e):null,child:Text(dataAvailable?'Open sample customer checkout':'Open sample USSD menu')),
      ],
      if(!compact&&e.status==PreviewStatus.pending)...[
        const SizedBox(height:12),
        if(e.service==Service.cashOut)
          const Text('Simulated provider approval. Customer PIN stays with the official provider.'),
        FilledButton(onPressed:online?()=>_mutate(()=>data.resolve(e,true)):null,child:const Text('Simulate provider confirmation')),
        TextButton(onPressed:online?()=>_mutate(()=>data.resolve(e,false)):null,child:const Text('Simulate failure')),
      ],
      if(!compact&&e.status==PreviewStatus.confirmed)...[
        const SizedBox(height:12),FilledButton(onPressed:online?()=>_mutate(()=>data.recordCash(e)):null,child:const Text('Record sample cash handover')),
      ],
      if(!compact&&e.service.business&&e.status==PreviewStatus.completed)...[
        Text(e.refunded?'Refunded (sample)':e.settled?'Settled (sample)':'Awaiting sample settlement'),
        if(!e.settled&&!e.refunded)...[
          TextButton(onPressed:online?()=>_mutate(()=>data.settleSample(e)):null,child:const Text('Simulate settlement')),
          TextButton(onPressed:online?()=>_refund(e):null,child:const Text('Simulate full refund')),
        ],
      ],
      if(e.status==PreviewStatus.completed||e.status==PreviewStatus.failed)
        TextButton(onPressed:()=>_receipt(e),style:TextButton.styleFrom(padding:EdgeInsets.zero,minimumSize:const Size(0,32)),child:const Text('Receipt')),
    ])));

  List<Widget> _connections()=>[
    SectionHeader(title:'My accounts',action:'Add',onAction:dataAvailable?_addAccount:null),
    if(wakala)...[
      _panel(Row(children:[const Icon(Icons.person_add_alt_1,color:SpColors.teal),const SizedBox(width:10),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Apply for agency',style:TextStyle(fontWeight:FontWeight.w800)),
          Text(applications.records.isEmpty?'New provider account':applications.records.length.toString()+' application(s)',style:const TextStyle(fontSize:12,color:SpColors.ink2))])),const Icon(Icons.chevron_right)]),onTap:_openApplications),
      const SizedBox(height:8),
    ],
    if(data.connected.isEmpty)_panel(const Text('Connect at least one provider.')),
    ...data.connected.map((a)=>_accountTile(a,toggle:true)),
    _heading('Available providers'),
    ...data.accounts.where((a)=>!a.connected).map((a)=>_accountTile(a,toggle:true)),
  ];

  List<Widget> _reports()=>[
    _heading('Overview'),
    _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(wakala?'Transaction volume':'Confirmed collections',style:const TextStyle(fontSize:12,color:SpColors.ink2)),
      const SizedBox(height:5),
      Text(_displayMoney(wakala?data.agencyVolume:data.collected),style:moneyStyle(size:25)),
      if(!_private)...[
        const SizedBox(height:12),
        Row(children:[Expanded(child:Text(data.completedCount.toString()+' completed')),
          Expanded(child:Text(data.pendingCount.toString()+' open')),Text(data.failedCount.toString()+' failed')]),
      ],
      if(!wakala)...[const Divider(height:24),Text('Refunds: '+_displayMoney(data.refundedTotal)),Text('Net: '+_displayMoney(data.netCollections)),
        Text('Awaiting settlement: '+_displayMoney(data.awaitingSettlement)),Text('Settled: '+_displayMoney(data.settledTotal))],
    ])),
    if(wakala)...[
      const SizedBox(height:10),
      _panel(const Row(children:[
        Icon(Icons.bar_chart_rounded,color:SpColors.teal),
        SizedBox(width:10),
        Expanded(child:Text('Commission reports',style:TextStyle(fontWeight:FontWeight.w800))),
        Icon(Icons.chevron_right,color:SpColors.inkMuted),
      ]),onTap:()=>openCommissionReports(context,network:_network,hidden:_private)),
    ],
    const SizedBox(height:10),_activityChart(),
    if(wakala)...[
      _heading('Cash reconciliation'),
      _panel(Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Expected cash',style:TextStyle(color:SpColors.ink2,fontSize:12)),
        Text(_displayMoney(data.cash),style:moneyStyle(size:22)),
        if(data.countedCash!=null)...[const SizedBox(height:6),Text('Counted: '+_displayMoney(data.countedCash!)),
          Text('Difference: '+_displayMoney(data.cashDifference!))],
        const SizedBox(height:8),
        FilledButton(style:FilledButton.styleFrom(minimumSize:const Size(0,44)),
          onPressed:online&&!data.unresolved?_cashCount:null,child:const Text('Record cash count')),
      ])),
    ],
    _heading(wakala?'Float by account':'Collections by account'),
    ...data.connected.map((a)=>_accountTile(a)),
  ];
}

enum _TestOutcome{
  approved('Approved'),pending('Pending'),failed('Failed');
  const _TestOutcome(this.label);
  final String label;
}
class _ProviderProcessing extends StatefulWidget{
  const _ProviderProcessing({required this.provider});
  final String provider;
  @override
  State<_ProviderProcessing> createState()=>_ProviderProcessingState();
}
class _ProviderProcessingState extends State<_ProviderProcessing>{
  int stage=0;
  @override
  void initState(){super.initState();_run();}
  Future<void> _run()async{
    // Read accessibility settings after the first frame, not in initState.
    await Future<void>.delayed(Duration.zero);
    if(!mounted)return;
    final reduced=MediaQuery.of(context).disableAnimations;
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:800));
    if(!mounted)return;setState(()=>stage=1);
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:800));
    if(!mounted)return;setState(()=>stage=2);
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:650));
    if(mounted)Navigator.of(context).pop(true);
  }
  @override
  Widget build(BuildContext context)=>PopScope(canPop:false,child:AlertDialog(
    content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.center,children:[
      ProviderMark(widget.provider,width:84,height:48),
      const SizedBox(height:18),const CircularProgressIndicator(),
      const SizedBox(height:18),
      AnimatedSwitcher(duration:const Duration(milliseconds:180),child:Text(
        ['Preparing instruction','Checking provider response','Checking status'][stage],
        key:ValueKey(stage),textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.w700))),
      const SizedBox(height:8),const Text('Test processing',style:TextStyle(color:SpColors.ink2,fontSize:12)),
    ])));
}
class _Draft{
  const _Draft(this.accountId,this.amount,this.reference,this.method,this.customerRef);
  final String accountId,reference;
  final int amount;
  final String? method,customerRef;
}
class _OperationForm extends StatefulWidget{
  const _OperationForm({required this.service,required this.data,this.preferred,this.hideBalances=false});
  final bool hideBalances;
  final Service service;
  final OperationsPreview data;
  final String? preferred;
  @override
  State<_OperationForm> createState()=>_OperationFormState();
}
class _OperationFormState extends State<_OperationForm>{
  int step=0;
  final form=GlobalKey<FormState>();
  final amount=TextEditingController();
  final reference=TextEditingController(text:'SAMPLE-001');
  final customer=TextEditingController(text:'SAMPLE-CUSTOMER-01');
  String? accountId,method;
  @override
  void initState(){super.initState();
    if(widget.data.connected.any((a)=>a.id==widget.preferred))accountId=widget.preferred;
    else if(widget.data.connected.length==1)accountId=widget.data.connected.first.id;
  }
  bool get needsCustomer=>widget.data.wakala&&widget.service!=Service.refill;
  bool get needsReference=>[Service.electricity,Service.school,Service.bill,Service.external].contains(widget.service);
  String get referenceLabel=>switch(widget.service){
    Service.electricity=>'Meter reference',
    Service.school=>'School reference',
    Service.bill=>'Bill reference',
    Service.external=>'Provider reference',
    _=>'Reference',
  };
  String get actionRef=>needsReference?reference.text.trim():needsCustomer?customer.text.trim():reference.text.trim();
  int get value=>int.tryParse(amount.text)??0;
  bool _eligible(SampleAccount a){
    if(!widget.data.canUseAccount(a,widget.service))return false;
    if(!widget.data.wakala)return true;
    if(widget.service==Service.cashOut)return widget.data.cash>=value;
    if(widget.service==Service.refill)return widget.data.refillReserve>=value;
    return a.balance>=value;
  }
  @override
  void dispose(){amount.dispose();reference.dispose();customer.dispose();super.dispose();}
  void _advance(){
    if(step==0){
      if(form.currentState?.validate()!=true)return;
      FocusScope.of(context).unfocus();
      setState((){step=1;if(accountId!=null&&!_eligible(widget.data.account(accountId!)))accountId=null;});
    }else if(step==1){
      if(accountId==null||!_eligible(widget.data.account(accountId!)))return;
      setState(()=>step=2);
    }else if(accountId!=null&&widget.data.supports(widget.service)&&_eligible(widget.data.account(accountId!))){
      Navigator.pop(context,_Draft(accountId!,value,actionRef,method,needsCustomer?customer.text.trim():null));
    }
  }
  Widget _provider(SampleAccount a)=>Padding(padding:const EdgeInsets.only(bottom:8),child:Material(
    color:Colors.white,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14),
      side:BorderSide(color:accountId==a.id?SpColors.teal:SpColors.border,width:accountId==a.id?2:1)),
    child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:3),
      leading:ProviderMark(a.provider,width:62,height:40),title:Text(a.provider),
      subtitle:Text(a.label+(widget.data.wakala&&!widget.hideBalances?' · '+_money(a.balance):''),style:const TextStyle(fontSize:11)),
      trailing:Icon(accountId==a.id?Icons.check_circle:Icons.chevron_right,
        color:accountId==a.id?SpColors.teal:SpColors.inkMuted),
      enabled:_eligible(a),onTap:_eligible(a)?()=>setState((){accountId=a.id;step=2;}):null)));
  Widget _row(String name,String value)=>Padding(padding:const EdgeInsets.symmetric(vertical:7),child:Row(children:[
    Expanded(child:Text(name,style:const TextStyle(color:SpColors.ink2,fontSize:13))),
    const SizedBox(width:8),Flexible(child:Text(value,textAlign:TextAlign.end,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:13))),
  ]));
  @override
  Widget build(BuildContext context){
    final account=accountId==null?null:widget.data.account(accountId!);
    return Scaffold(backgroundColor:SpColors.ground,appBar:AppBar(title:Text(widget.service.label),
      leading:IconButton(icon:const Icon(Icons.arrow_back_rounded),onPressed:(){if(step==0)Navigator.pop(context);else setState(()=>step--);})),
      body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:520),
        child:Column(children:[
          Padding(padding:const EdgeInsets.fromLTRB(18,14,18,0),child:JourneyStations(labels:const ['Details','Provider','Confirm'],active:step)),
          Expanded(child:ListView(key:ValueKey(step),padding:const EdgeInsets.all(18),children:[
            if(step==0)Form(key:form,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text('Enter amount',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:12),
              TextFormField(controller:amount,keyboardType:TextInputType.number,
                style:moneyStyle(size:28),inputFormatters:[FilteringTextInputFormatter.digitsOnly],
                decoration:const InputDecoration(prefixText:'TZS ',hintText:'0'),
                validator:(s){final n=int.tryParse(s??'');return n==null||n<100||n>10000000?'Enter TZS 100–10,000,000':null;}),
              if(needsReference)...[const SizedBox(height:14),
                TextFormField(controller:reference,decoration:InputDecoration(labelText:referenceLabel),
                  maxLength:40,validator:(s)=>RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(s?.trim()??'')?null:'Use a SAMPLE-reference')],
              if(needsCustomer)...[const SizedBox(height:12),
                TextFormField(controller:customer,decoration:const InputDecoration(labelText:'Customer number / reference (test)',helperText:'Use a SAMPLE-reference, not a real number.'),
                  validator:(s)=>RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(s?.trim()??'')?null:'Use a synthetic customer reference')],
              if(widget.service==Service.refill)...[const SizedBox(height:12),
                DropdownButtonFormField<String>(initialValue:method,isExpanded:true,decoration:const InputDecoration(labelText:'Float supplier'),
                  items:OperationsPreview.refillSources.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
                  onChanged:(v)=>setState(()=>method=v),validator:(v)=>v==null?'Choose a supplier':null)],
            ])),
            if(step==1)...[
              Text('Choose provider',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:5),Text(_money(value),style:moneyStyle(size:24)),
              const SizedBox(height:14),
              ...widget.data.connected.map(_provider),
              if(!widget.data.connected.any(_eligible))
                const InfoNotice(text:'No eligible account with available funds for this service.',tone:PillTone.warning),
            ],
            if(step==2&&account!=null)...[
              Row(children:[ProviderMark(account.provider,width:72,height:46),const SizedBox(width:10),Expanded(child:Text(account.provider,style:Theme.of(context).textTheme.titleLarge))]),
              const SizedBox(height:18),
              Text('Review & confirm',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:10),Text(_money(value),style:moneyStyle(size:32)),
              const SizedBox(height:12),
              _row('Service',widget.service.label),_row('Account',account.label),
              if(needsReference)_row(referenceLabel,reference.text.trim()),
              if(needsCustomer)_row('Customer',customer.text.trim()),
              if(widget.data.wakala&&!widget.hideBalances)_row('Current float',_money(account.balance)),
              if(widget.service==Service.cashOut&&!widget.hideBalances)_row('Physical cash',_money(widget.data.cash)),
              _row('Channel',widget.data.channel?.label??'Unavailable'),
              const SizedBox(height:14),
              const Text('Test instruction. Real authorization must take place through the provider’s approved method; never enter a provider PIN here.',style:TextStyle(color:SpColors.ink2,fontSize:12)),
            ],
          ])),
          Padding(padding:const EdgeInsets.fromLTRB(18,6,18,12),child:FilledButton(
            onPressed:step==1&&(account==null||!_eligible(account))?null:_advance,
            child:Text(step==0?'Continue':step==1?'Review':'Confirm'))),
        ])))),
    );
  }
}

class _TransactionReceipt extends StatelessWidget{
  const _TransactionReceipt({required this.entry,required this.accountLabel});
  final PreviewEntry entry;
  final String accountLabel;
  bool get completed=>entry.status==PreviewStatus.completed;
  bool get failed=>entry.status==PreviewStatus.failed;
  String get headline=>completed?'Transaction completed':failed?'Transaction failed':
    entry.status==PreviewStatus.confirmed?'Cash handover pending':'Awaiting confirmation';
  Widget _row(String label,String value)=>Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Row(children:[
    Expanded(child:Text(label,style:const TextStyle(fontSize:13,color:SpColors.ink2))),
    const SizedBox(width:8),Flexible(child:Text(value,textAlign:TextAlign.end,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w700))),
  ]));
  Widget _panel(Widget child)=>Container(padding:const EdgeInsets.all(14),
    decoration:BoxDecoration(color:Colors.white,border:Border.all(color:SpColors.line),borderRadius:BorderRadius.circular(14)),child:child);
  Widget _message(String name,IconData icon)=>_panel(Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Icon(icon,size:22,color:SpColors.teal),const SizedBox(width:10),
    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(name,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:13)),
      const SizedBox(height:4),Text(entry.service.label+' · '+_money(entry.amount)+' · '+entry.id,style:const TextStyle(fontSize:12)),
      const SizedBox(height:3),const Text('Not sent · test message',style:TextStyle(color:SpColors.ink2,fontSize:11)),
    ])),
  ]));
  @override
  Widget build(BuildContext context)=>Scaffold(backgroundColor:SpColors.ground,
    appBar:AppBar(title:const Text('Transaction'),leading:IconButton(tooltip:'Close',onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close))),
    body:PrismScene(stage:completed?2:1,accent:completed?SpColors.positive:failed?SpColors.negative:SpColors.warning,
      child:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:500),
        child:Column(children:[
          Expanded(child:ListView(padding:const EdgeInsets.fromLTRB(18,20,18,12),children:[
            Center(child:CompletionCue(success:completed,pending:!completed&&!failed)),
            const SizedBox(height:10),
            Text(headline,textAlign:TextAlign.center,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),
            const SizedBox(height:5),Text(entry.service.label,textAlign:TextAlign.center,style:const TextStyle(color:SpColors.ink2)),
            const SizedBox(height:7),Text(_money(entry.amount),textAlign:TextAlign.center,style:moneyStyle(size:32)),
            const SizedBox(height:12),
            _panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[ProviderMark(entry.provider),const SizedBox(width:8),Expanded(child:Text(entry.provider,style:const TextStyle(fontWeight:FontWeight.w800))),const Text('Test record',style:TextStyle(fontSize:11,color:SpColors.warning))]),
              const Divider(height:20),
              _row('Account',accountLabel),_row('Record',entry.id),_row('Reference',entry.reference),
              if(entry.customerRef!=null)_row('Customer',entry.customerRef!),
              _row('Status',_status(entry)),_row('Channel',entry.lastChannel.label),
              _row('Date',DateFormat('dd MMM · HH:mm').format(entry.createdAt)),
              if(entry.payerMethod!=null)_row('Method',entry.payerMethod!),
              if(entry.service.business)_row('Settlement',entry.refunded?'Refunded (test)':entry.settled?'Settled (test)':'Not settled'),
            ])),
            if(completed)...[
              const SizedBox(height:14),const Text('Receipt messages',style:TextStyle(fontWeight:FontWeight.w800,fontSize:14)),
              const SizedBox(height:7),_message('Agent message',Icons.receipt_long_outlined),
              if(entry.customerRef!=null)...[const SizedBox(height:7),_message('Customer message',Icons.chat_bubble_outline_rounded)],
            ],
            if(!completed)const Padding(padding:EdgeInsets.only(top:10),child:Text('Review activity before repeating this instruction.',style:TextStyle(color:SpColors.ink2,fontSize:12))),
            const SizedBox(height:10),const Text('Test record · not proof of payment. No SMS has been sent.',style:TextStyle(color:SpColors.ink2,fontSize:11)),
          ])),
          Padding(padding:const EdgeInsets.fromLTRB(18,6,18,12),child:SizedBox(width:double.infinity,
            child:FilledButton(onPressed:()=>Navigator.pop(context),child:const Text('Done')))),
        ]))))));
}
