import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/solara.dart';
import 'preview.dart';

String _money(int value) => 'TZS ${NumberFormat.decimalPattern('en_US').format(value)}';
String _status(PreviewEntry e) => switch(e.status) {
  PreviewStatus.created => 'Awaiting sample customer',
  PreviewStatus.pending => 'Awaiting sample provider confirmation',
  PreviewStatus.confirmed => 'Sample confirmed - cash not handed over',
  PreviewStatus.completed => 'Sample completed',
  PreviewStatus.failed => 'Sample failed',
};

class OperationsWorkspace extends StatefulWidget {
  const OperationsWorkspace({super.key,required this.workspace});
  final WorkspaceType workspace;
  @override
  State<OperationsWorkspace> createState() => _OperationsWorkspaceState();
}

class _OperationsWorkspaceState extends State<OperationsWorkspace> {
  final agency=OperationsPreview();
  final business=OperationsPreview(wakala:false);
  late bool wakala=widget.workspace!=WorkspaceType.business;
  OperationsPreview get data=>wakala?agency:business;
  int tab=0;
  bool onlyOpen=false;
  static const colors=<String,Color>{
    'M-Pesa':Color(0xFFC92439),'Mixx by Yas':Color(0xFF245DBD),
    'Airtel Money':Color(0xFFE22E35),'HaloPesa':Color(0xFFB27A00),
    'CRDB':Color(0xFF14784A),'NBC':Color(0xFF2356A4),'Selcom':Color(0xFF8556C7),
  };
  static const icons=<Service,IconData>{
    Service.cashIn:Icons.south_west_rounded,Service.cashOut:Icons.north_east_rounded,
    Service.send:Icons.send_rounded,Service.electricity:Icons.bolt_rounded,
    Service.school:Icons.school_rounded,Service.bill:Icons.receipt_long_rounded,
    Service.airtime:Icons.phone_android_rounded,Service.refill:Icons.account_balance_wallet_rounded,
    Service.collection:Icons.payments_rounded,Service.pushBill:Icons.notifications_active_rounded,
    Service.link:Icons.link_rounded,Service.qr:Icons.qr_code_rounded,Service.external:Icons.call_received_rounded,
  };
  List<Service> get services=>wakala
    ? const [Service.cashIn,Service.cashOut,Service.send,Service.electricity,Service.school,Service.bill,Service.airtime,Service.refill]
    : const [Service.collection,Service.link,Service.pushBill,Service.qr,Service.external];

  void _message(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));
  void _mutate(VoidCallback work) {
    try {setState(work);} catch(e){_message(e.toString());}
  }
  Future<void> _open(Service service,{String? preferred}) async {
    final scope=data;
    if ((scope.wakala && scope.unresolved) || scope.connected.isEmpty) {
      _message('Resolve pending agency activity or connect a sample account first.');
      return;
    }
    final result=await Navigator.of(context).push<_Draft>(MaterialPageRoute(
      builder:(_)=>_OperationForm(service:service,data:scope,preferred:preferred)));
    if(!mounted || result==null)return;
    try {
      setState((){
        if(service==Service.external) {
          if(!scope.recordExternalSample(result.accountId,result.amount,result.reference)) {
            throw StateError('This sample provider reference was already recorded.');
          }
        } else {
          scope.start(service,result.accountId,result.amount,result.reference,payerMethod:result.method);
        }
        tab=1;onlyOpen=false;
      });
      _message(service==Service.external?'Sample provider event recorded.':'Sample payment instruction created.');
    } catch(e){_message(e.toString());}
  }

  Future<void> _addAccount() async {
    final scope=data;
    final provider=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('Add sample account'),
      children:OperationsPreview.providers.where((p)=>!scope.wakala||p!='Selcom').map((p)=>SimpleDialogOption(
        onPressed:()=>Navigator.pop(ctx,p),child:Text(p))).toList(),
    ));
    if(mounted&&provider!=null)_mutate(()=>scope.addSampleAccount(provider));
  }

  Future<void> _checkout(PreviewEntry e) async {
    final scope=data;
    final method=await showModalBottomSheet<String>(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(
      child:SingleChildScrollView(padding:const EdgeInsets.all(20),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
          const SurePesaLogo(size:24),const SizedBox(height:12),
          const Text('SAMPLE CUSTOMER CHECKOUT'),
          Text(_money(e.amount),style:moneyStyle(size:30)),
          Text('Receiving account: ${scope.account(e.accountId).label} · ${e.provider}'),
          const SizedBox(height:12),
          const Text('Select how the customer pays. No real link, QR or USSD request will be sent.'),
          ...OperationsPreview.paymentMethods.map((m)=>ListTile(title:Text(m),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.pop(ctx,m))),
        ]))));
    if(mounted&&method!=null)_mutate(()=>scope.beginCheckout(e,method));
  }

  void _receipt(PreviewEntry e) {
    showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Sample payment record'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(_money(e.amount),style:moneyStyle(size:28)),
        const SizedBox(height:8),Text(_status(e)),Text(e.service.label),
        Text('Provider: ${e.provider}'),Text('Account: ${data.account(e.accountId).label}'),
        if(e.payerMethod!=null)Text('Method/source: ${e.payerMethod}'),
        Text('Reference: ${e.reference}'),Text('Record: ${e.id}'),
        Text(DateFormat('dd MMM yyyy HH:mm').format(e.createdAt)),
        const SizedBox(height:12),
        const Text('SANDBOX. Not proof of payment or a real receipt.'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
    ));
  }

  @override
  Widget build(BuildContext context)=>GradientBackground(child:Scaffold(
    appBar:AppBar(title:const SurePesaLogo(onDark:true,size:24),actions:[
      IconButton(tooltip:'Activity inbox (${data.pendingCount} open)',onPressed:()=>setState(()=>tab=1),icon:const Icon(Icons.notifications_none_rounded))
    ]),
    body:SafeArea(top:false,child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),
      child:ListView(padding:const EdgeInsets.fromLTRB(16,16,16,24),children:[
        const Text('SANDBOX PREVIEW · Sample data only. No real payments or account connections.',style:TextStyle(color:SpColors.warning,fontWeight:FontWeight.w600,fontSize:12)),
        const SizedBox(height:12),
        if(widget.workspace==WorkspaceType.both)
          SegmentedButton<bool>(segments:const [
            ButtonSegment(value:false,label:Text('Business'),icon:Icon(Icons.storefront_rounded)),
            ButtonSegment(value:true,label:Text('Wakala'),icon:Icon(Icons.point_of_sale_rounded)),
          ],selected:{wakala},onSelectionChanged:(v)=>setState((){wakala=v.first;tab=0;onlyOpen=false;}))
        else Text(wakala?'Wakala workspace':'Business workspace',style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:16),
        if(tab==0)..._home(),
        if(tab==1)..._activity(),
        if(tab==2)..._connections(),
        if(tab==3)..._reports(),
        if(tab==4)..._assistant(),
      ])))),
    bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),
      destinations:const [
        NavigationDestination(icon:Icon(Icons.home_outlined),label:'Home'),
        NavigationDestination(icon:Icon(Icons.receipt_long_outlined),label:'Activity'),
        NavigationDestination(icon:Icon(Icons.hub_outlined),label:'Connect'),
        NavigationDestination(icon:Icon(Icons.bar_chart_rounded),label:'Reports'),
        NavigationDestination(icon:Icon(Icons.auto_awesome_outlined),label:'Assistant'),
      ]),
  ));

  Widget _heading(String text)=>Padding(padding:const EdgeInsets.fromLTRB(0,18,0,8),child:Text(text,
    style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800)));
  Widget _accountTile(SampleAccount a,{bool toggle=false})=>Padding(padding:const EdgeInsets.only(bottom:8),
    child:SpCard(padding:const EdgeInsets.all(4),child:ListTile(
      leading:CircleAvatar(backgroundColor:colors[a.provider],child:Text(a.provider[0],style:const TextStyle(color:Colors.white))),
      title:Text(a.provider),subtitle:Text('${a.label}${wakala&&a.balance<100000?' · Low float':''}'),
      trailing:toggle?Switch(value:a.connected,onChanged:(v)=>_mutate(()=>data.setConnected(a.id,v))):
        Text(_money(wakala?a.balance:data.collectionFor(a.id)),style:moneyStyle(size:13)),
    )));

  List<Widget> _home()=>[
    SolaraHero(padding:const EdgeInsets.all(12),child:Container(padding:const EdgeInsets.all(22),decoration:BoxDecoration(
      gradient:SpColors.brandGradient,borderRadius:BorderRadius.circular(SpRadii.hero)),child:Column(
        crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(wakala?'Connected electronic float':'Sample confirmed collections',style:const TextStyle(color:Colors.white)),
          const SizedBox(height:8),Text(_money(wakala?data.totalFloat:data.collected),style:moneyStyle(size:31,color:Colors.white)),
          const SizedBox(height:16),Text(wakala?'Recorded physical cash · ${_money(data.cash)}':'Across providers · Not a SUREPESA wallet balance',
            style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600)),
        ]))),
    _heading(wakala?'Agency services':'Accept payments'),
    GridView.count(crossAxisCount:3,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),childAspectRatio:1.05,crossAxisSpacing:9,mainAxisSpacing:9,
      children:services.map((s)=>SpCard(padding:const EdgeInsets.all(8),onTap:()=>_open(s),child:Column(
        mainAxisAlignment:MainAxisAlignment.center,children:[
          Icon(icons[s],color:SpColors.teal,size:26),const SizedBox(height:8),
          Text(s.label,textAlign:TextAlign.center,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700)),
        ]))).toList()),
    _heading(wakala?'Agency accounts':'Collection channels'),
    ...data.connected.map((a)=>_accountTile(a)),
    _heading('Latest activity'),
    if(data.entries.isEmpty)const SpCard(child:Text('No sample activity yet.'))
    else ...data.entries.take(3).map(_entryCard),
  ];

  List<Widget> _activity()=>[
    _heading('Transaction inbox'),
    Text('${data.pendingCount} open · ${data.completedCount} completed'),
    SwitchListTile(title:const Text('Open requests only'),value:onlyOpen,onChanged:(v)=>setState(()=>onlyOpen=v)),
    if(data.entries.where((e)=>!onlyOpen||e.open).isEmpty)const SpCard(child:Text('No matching sample records.')),
    ...data.entries.where((e)=>!onlyOpen||e.open).map(_entryCard),
  ];

  Widget _entryCard(PreviewEntry e)=>Padding(padding:const EdgeInsets.only(bottom:10),child:SpCard(child:Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(e.service.label,style:const TextStyle(fontWeight:FontWeight.w800))),Text(_money(e.amount),style:moneyStyle())]),
      const SizedBox(height:5),Text('${e.provider} · ${data.account(e.accountId).label}'),
      Text('${e.id} · ${e.reference}'),
      if(e.payerMethod!=null)Text('Method/source: ${e.payerMethod}'),
      const SizedBox(height:6),Text(_status(e),style:TextStyle(color:e.status==PreviewStatus.failed?SpColors.negative:e.open?SpColors.warning:SpColors.positive)),
      if(e.status==PreviewStatus.created)...[
        const SizedBox(height:12),FilledButton(onPressed:()=>_checkout(e),child:const Text('Open sample customer checkout')),
      ],
      if(e.status==PreviewStatus.pending)...[
        const SizedBox(height:12),
        if(e.service==Service.cashOut||e.service==Service.pushBill)
          const Text('Simulated provider approval. Customer PIN stays with the official provider.'),
        FilledButton(onPressed:()=>_mutate(()=>data.resolve(e,true)),child:const Text('Simulate provider confirmation')),
        TextButton(onPressed:()=>_mutate(()=>data.resolve(e,false)),child:const Text('Simulate failure')),
      ],
      if(e.status==PreviewStatus.confirmed)...[
        const SizedBox(height:12),FilledButton(onPressed:()=>_mutate(()=>data.recordCash(e)),child:const Text('Record sample cash handover')),
      ],
      if(e.status==PreviewStatus.completed||e.status==PreviewStatus.failed)
        TextButton(onPressed:()=>_receipt(e),child:const Text('View sample record')),
    ])));

  List<Widget> _connections()=>[
    _heading('Connect financial services'),
    const Text('Synthetic accounts only. Each line or merchant account is tracked separately; no real credentials or SIM PINs.'),
    const SizedBox(height:12),FilledButton(onPressed:_addAccount,child:const Text('Add sample account')),
    const SizedBox(height:12),...data.accounts.map((a)=>_accountTile(a,toggle:true)),
  ];

  List<Widget> _reports()=>[
    _heading(wakala?'Agency reports':'Business reports'),
    const Text('Current preview session only. Amounts exclude unconfirmed and failed operations.'),
    const SizedBox(height:12),
    SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(wakala?'Completed agency volume':'Confirmed collections'),
      Text(_money(wakala?data.agencyVolume:data.collected),style:moneyStyle(size:28)),
      const Divider(),Text('Completed: ${data.completedCount}'),Text('Open: ${data.pendingCount}'),Text('Failed: ${data.failedCount}'),
      if(wakala)const Text('Commissions: not available until a provider supplies actual commission data.'),
    ])),
    _heading(wakala?'Electronic float by account':'Confirmed collections by receiving account'),
    ...data.accounts.map((a)=>_accountTile(a)),
  ];

  List<Widget> _assistant(){
    final low=data.connected.where((a)=>a.balance<100000).toList();
    return [
      _heading('SUREPESA Assistant'),
      const Text('Rule-based local preview. No AI, background monitoring or live supplier integration.'),
      const SizedBox(height:12),
      if(wakala)SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Physical cash: ${_money(data.cash)}'),
        Text('Sample funding reserve: ${_money(data.refillReserve)}'),
        if(low.isEmpty)const Text('No connected accounts below TZS 100,000.'),
        for(final a in low)...[
          const SizedBox(height:12),
          Text('${a.provider} · ${a.label}: ${_money(a.balance)}',style:const TextStyle(color:SpColors.warning,fontWeight:FontWeight.w700)),
          FilledButton(onPressed:()=>_open(Service.refill,preferred:a.id),child:const Text('Preview replenishment')),
        ],
      ])),
      if(!wakala)SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${data.pendingCount} payment requests need follow-up'),
        Text('${data.completedCount} sample collections confirmed'),
        TextButton(onPressed:()=>setState((){tab=1;onlyOpen=true;}),child:const Text('Review outstanding payments')),
      ])),
      const SizedBox(height:12),
      SpCard(child:Text(data.unresolved?'Some sample operations are outstanding.':'No outstanding sample operations.')),
    ];
  }
}

class _Draft {
  const _Draft(this.accountId,this.amount,this.reference,this.method);
  final String accountId,reference;
  final int amount;
  final String? method;
}

class _OperationForm extends StatefulWidget{
  const _OperationForm({required this.service,required this.data,this.preferred});
  final Service service;
  final OperationsPreview data;
  final String? preferred;
  @override
  State<_OperationForm> createState()=>_OperationFormState();
}

class _OperationFormState extends State<_OperationForm>{
  final form=GlobalKey<FormState>();
  final amount=TextEditingController(text:'50000');
  final reference=TextEditingController(text:'SAMPLE-001');
  late String accountId=widget.data.connected.any((a)=>a.id==widget.preferred)?widget.preferred!:widget.data.connected.first.id;
  String? method;
  List<String> get methods=>widget.service==Service.refill?OperationsPreview.refillSources:widget.service==Service.pushBill?OperationsPreview.paymentMethods:const [];
  @override
  void dispose(){amount.dispose();reference.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.service.label)),
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:520),child:Form(key:form,
      child:ListView(padding:const EdgeInsets.all(18),children:[
        const Text('Sample operation. Do not enter real personal details, SIM PINs or credentials.'),
        const SizedBox(height:16),
        DropdownButtonFormField<String>(initialValue:accountId,isExpanded:true,decoration:InputDecoration(labelText:widget.data.wakala?'Agency account':'Receiving account'),
          items:widget.data.connected.map((a)=>DropdownMenuItem(value:a.id,child:Text('${a.provider} · ${a.label}',overflow:TextOverflow.ellipsis))).toList(),
          onChanged:(v){if(v!=null)setState(()=>accountId=v);}),
        const SizedBox(height:12),
        if(methods.isNotEmpty)...[
          DropdownButtonFormField<String>(initialValue:method,isExpanded:true,decoration:InputDecoration(labelText:widget.service==Service.refill?'Float supplier':'Customer payment method'),
            items:methods.map((m)=>DropdownMenuItem(value:m,child:Text(m))).toList(),onChanged:(v)=>setState(()=>method=v),
            validator:(v)=>v==null?'Select a sample option':null),
          const SizedBox(height:12),
        ],
        TextFormField(controller:amount,decoration:const InputDecoration(labelText:'Amount (TZS)'),keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
          validator:(s){final a=int.tryParse(s??'');return a==null||a<100||a>10000000?'Enter TZS 100 to 10,000,000':null;}),
        const SizedBox(height:12),
        TextFormField(controller:reference,maxLength:40,decoration:InputDecoration(labelText:widget.service==Service.external?'Sample provider transaction reference':widget.service==Service.electricity?'Sample meter reference':widget.service==Service.school?'Sample school reference':'Sample customer / bill reference'),
          validator:(s)=>(s??'').trim().isEmpty?'Enter a sample reference':null),
        if(widget.data.wakala)Text('Sample electronic float: ${_money(widget.data.account(accountId).balance)}'),
        if(widget.service==Service.cashOut)Text('Physical cash: ${_money(widget.data.cash)}'),
        if(widget.service==Service.refill)Text('Sample reserve: ${_money(widget.data.refillReserve)}'),
        if(widget.service.checkout)const Text('Customer chooses their payment method in the local checkout preview.'),
        if(widget.service==Service.external)const Text('This explicitly simulates a successful external provider event.'),
        const SizedBox(height:16),
        FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,_Draft(accountId,int.parse(amount.text),reference.text,method));},
          child:Text(widget.service==Service.external?'Record sample incoming payment':'Create sample request')),
      ]))))));
}
