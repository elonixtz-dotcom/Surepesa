import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/prism_journey.dart';
import 'agency_applications.dart';
import 'preview.dart';
import 'provider_connection_ui.dart';
import 'provider_mark.dart';

Future<void> openAgencyApplications(BuildContext context,{required OperationsPreview scope,required AgencyApplications store})=>
  Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_ApplicationPage(scope:scope,store:store)));

class _ApplicationPage extends StatefulWidget{
  const _ApplicationPage({required this.scope,required this.store});
  final OperationsPreview scope;
  final AgencyApplications store;
  @override State<_ApplicationPage> createState()=>_ApplicationPageState();
}
class _ApplicationPageState extends State<_ApplicationPage>{
  bool busy=false;
  void _error(Object e){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  Future<void> _new()async{
    if(busy)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_ApplicationWizard(scope:widget.scope,store:widget.store)));
    if(mounted)setState((){});
  }
  Future<void> _activate(SampleAgencyApplication a)async{
    if(busy)return;
    setState(()=>busy=true);
    try{
      final candidate=widget.store.candidate(widget.scope,a);
      final snapshot=await showSampleProviderConnection(context,fixture:widget.scope.providerFixture(candidate),channel:()=>widget.scope.channel);
      if(!mounted||snapshot==null)return;
      setState(()=>widget.store.activate(widget.scope,a,snapshot));
    }catch(e){if(mounted)_error(e);}
    finally{if(mounted)setState(()=>busy=false);}
  }
  void _review(SampleAgencyApplication a,bool approved){
    try{setState(()=>widget.store.review(widget.scope,a,approved:approved));}catch(e){_error(e);}
  }
  Widget _record(SampleAgencyApplication a)=>Card(margin:const EdgeInsets.only(bottom:10),child:Padding(
    padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[ProviderMark(a.provider),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(a.provider,style:const TextStyle(fontWeight:FontWeight.w800)),Text(a.id,style:const TextStyle(fontSize:12,color:SpColors.ink2)),
      ]))]),
      const SizedBox(height:9),Text(a.status.label,style:TextStyle(fontWeight:FontWeight.w700,
        color:a.status==AgencyApplicationStatus.denied?SpColors.negative:a.status==AgencyApplicationStatus.pending?SpColors.warning:SpColors.positive)),
      Text(a.businessType+' · '+a.businessRef,style:const TextStyle(fontSize:12)),
      if(a.status==AgencyApplicationStatus.pending)ExpansionTile(tilePadding:EdgeInsets.zero,
        title:const Text('Test provider review',style:TextStyle(fontSize:12)),
        children:[Row(children:[
          Expanded(child:OutlinedButton(onPressed:busy||!widget.scope.dataAvailable?null:()=>_review(a,false),child:const Text('Decline'))),
          const SizedBox(width:8),
          Expanded(child:FilledButton(onPressed:busy||!widget.scope.dataAvailable?null:()=>_review(a,true),child:const Text('Approve test'))),
        ])]),
      if(a.status==AgencyApplicationStatus.approved)...[
        const SizedBox(height:9),
        FilledButton(onPressed:busy||!widget.scope.dataAvailable?null:()=>_activate(a),child:const Text('Activate approved account')),
      ],
      if(a.status==AgencyApplicationStatus.activated)const Padding(padding:EdgeInsets.only(top:6),
        child:Text('Available in Accounts. No funds credited by registration.',style:TextStyle(fontSize:12,color:SpColors.ink2))),
    ])));
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:SpColors.ground,
    appBar:AppBar(title:const Text('Agency applications')),
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:500),
      child:ListView(padding:const EdgeInsets.all(18),children:[
        Text('Start or grow your agency',style:Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height:8),
        const Text('Apply to a provider without an existing agency account. Approval and activation are separate.'),
        const SizedBox(height:14),
        FilledButton(onPressed:busy||!widget.scope.dataAvailable?null:_new,child:const Text('New application')),
        const SizedBox(height:12),
        const Text('Preview applications stay on this session. Nothing is sent to a provider.',style:TextStyle(fontSize:12,color:SpColors.ink2)),
        const SizedBox(height:16),
        if(widget.store.records.isEmpty)const Text('No applications yet.',style:TextStyle(color:SpColors.ink2)),
        for(final a in widget.store.records)_record(a),
      ])))));
}

class _ApplicationWizard extends StatefulWidget{
  const _ApplicationWizard({required this.scope,required this.store});
  final OperationsPreview scope;
  final AgencyApplications store;
  @override State<_ApplicationWizard> createState()=>_ApplicationWizardState();
}
class _ApplicationWizardState extends State<_ApplicationWizard>{
  int stage=0;
  bool submitting=false,confirmed=false;
  String? provider;
  String type=AgencyApplications.businessTypes.first;
  final form=GlobalKey<FormState>();
  final businessRef=TextEditingController(text:'SAMPLE-AGENCY');
  final capital=TextEditingController();
  @override void dispose(){businessRef.dispose();capital.dispose();super.dispose();}
  Future<void> _next()async{
    if(submitting)return;
    if(stage==0){if(provider!=null)setState(()=>stage=1);return;}
    if(stage==1){if(form.currentState?.validate()==true){FocusScope.of(context).unfocus();setState(()=>stage=2);}return;}
    if(!confirmed||provider==null)return;
    setState(()=>submitting=true);
    final reduced=MediaQuery.of(context).disableAnimations;
    await Future<void>.delayed(reduced?Duration.zero:const Duration(milliseconds:900));
    if(!mounted)return;
    try{
      widget.store.submit(widget.scope,provider:provider!,businessRef:businessRef.text.trim(),businessType:type,
        capital:int.parse(capital.text),confirmed:confirmed);
      Navigator.pop(context);
    }catch(e){setState(()=>submitting=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!submitting,child:Scaffold(backgroundColor:SpColors.ground,
    appBar:AppBar(title:const Text('Apply for agency'),leading:IconButton(icon:const Icon(Icons.arrow_back_rounded),
      onPressed:submitting?null:(){if(stage==0)Navigator.pop(context);else setState(()=>stage--);})),
    body:PrismScene(stage:stage,child:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:480),
      child:Column(children:[
        Padding(padding:const EdgeInsets.fromLTRB(18,16,18,4),child:JourneyStations(labels:const ['Provider','Details','Review'],active:stage)),
        Expanded(child:ListView(padding:const EdgeInsets.all(18),children:[
          JourneyTransition(child:Column(key:ValueKey(stage),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            if(stage==0)...[
              Text('Choose a provider',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:7),const Text('Start with one provider. Apply to others later.'),
              const SizedBox(height:12),
              for(final p in OperationsPreview.providers.where((p)=>p!='Selcom'))Card(child:ListTile(
                leading:ProviderMark(p),title:Text(p),trailing:Icon(provider==p?Icons.check_circle:Icons.radio_button_unchecked),
                onTap:()=>setState(()=>provider=p))),
            ],
            if(stage==1)Form(key:form,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text('Your agency details',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:7),const Text('Use test details only. Actual provider-specific requirements are not yet connected.'),
              const SizedBox(height:14),
              TextFormField(controller:businessRef,decoration:const InputDecoration(labelText:'Sample business reference'),
                validator:(s)=>RegExp(r'^SAMPLE-[A-Za-z0-9-]{1,30}$').hasMatch(s?.trim()??'')?null:'Enter a SAMPLE-reference'),
              const SizedBox(height:12),
              DropdownButtonFormField<String>(initialValue:type,isExpanded:true,decoration:const InputDecoration(labelText:'Business type'),
                items:AgencyApplications.businessTypes.map((t)=>DropdownMenuItem(value:t,child:Text(t))).toList(),
                onChanged:(v){if(v!=null)setState(()=>type=v);}),
              const SizedBox(height:12),
              TextFormField(controller:capital,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
                decoration:const InputDecoration(labelText:'Declared working capital (TZS)',helperText:'For sample review; not a balance or required minimum.'),
                validator:(s){final n=int.tryParse(s??'');return n==null||n<=0||n>1000000000?'Enter a positive sample amount':null;}),
              const SizedBox(height:12),
              const Text('A real application may require business registration, premises, identity and proof of capital. No real documents are collected here.',style:TextStyle(color:SpColors.ink2,fontSize:12)),
            ])),
            if(stage==2)...[
              Text('Review application',style:Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height:12),
              Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[ProviderMark(provider!),const SizedBox(width:8),Expanded(child:Text(provider!,style:const TextStyle(fontWeight:FontWeight.w800)))]),
                const Divider(height:20),Text(type),Text(businessRef.text.trim()),
                Text('Declared capital: TZS '+NumberFormat.decimalPattern('en_US').format(int.tryParse(capital.text)??0)),
              ]))),
              CheckboxListTile(contentPadding:EdgeInsets.zero,value:confirmed,onChanged:submitting?null:(v)=>setState(()=>confirmed=v==true),
                title:const Text('I confirm these sample details.')),
              const Text('Submission creates a pending test application. It does not grant approval, a till or funds.',style:TextStyle(fontSize:12,color:SpColors.ink2)),
              if(submitting)const Padding(padding:EdgeInsets.all(18),child:Center(child:CircularProgressIndicator())),
            ],
          ])),
        ])),
        Padding(padding:const EdgeInsets.fromLTRB(18,6,18,14),child:SizedBox(width:double.infinity,
          child:FilledButton(onPressed:submitting||(stage==0&&provider==null)||(stage==2&&!confirmed)?null:_next,
            child:Text(submitting?'Submitting test application…':stage==2?'Submit application':'Continue')))),
      ])))))));
}
