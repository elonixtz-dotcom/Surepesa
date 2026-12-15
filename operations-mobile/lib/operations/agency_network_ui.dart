import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import 'agency_network.dart';

Future<String?> openAgencyNetwork(BuildContext context,{required AgencyNetwork network,required bool hidden})=>
  Navigator.of(context).push<String>(MaterialPageRoute(builder:(_)=>_NetworkPage(network:network,hidden:hidden)));

class _NetworkPage extends StatefulWidget {
  const _NetworkPage({required this.network,required this.hidden});
  final AgencyNetwork network;
  final bool hidden;
  @override State<_NetworkPage> createState()=>_NetworkPageState();
}
class _NetworkPageState extends State<_NetworkPage>{
  AgencyNetwork get network=>widget.network;
  String money(int value)=>widget.hidden?'••••••':'TZS '+NumberFormat.decimalPattern('en_US').format(value);
  void _error(Object e)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));
  Future<void> _create()async{
    final result=await showDialog<String>(context:context,builder:(_)=>const _OutletNameDialog());
    if(!mounted||result==null)return;
    try{setState(()=>network.create(result));}catch(e){_error(e);}
  }
  Future<void> _opening(AgencyOutlet outlet)async{
    final result=await showDialog<(int,int)>(context:context,builder:(_)=>const _OpeningDialog());
    if(!mounted||result==null)return;
    try{setState(()=>outlet.recordSampleOpening(cash:result.$1,reserve:result.$2,confirmed:true));}catch(e){_error(e);}
  }
  Future<void> _assign(AgencyOutlet outlet)async{
    final result=await showDialog<SampleOperatorAssignment>(context:context,builder:(_)=>const _AssignmentDialog());
    if(!mounted||result==null)return;
    try{setState(()=>outlet.assignSampleOperator(result.reference,result.role));}catch(e){_error(e);}
  }
  Future<void> _remove(AgencyOutlet outlet,SampleOperatorAssignment a)async{
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Remove test assignment?'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
    if(mounted&&confirmed==true)setState(()=>outlet.removeSampleOperator(a));
  }
  Widget _metric(String label,int amount,{bool dark=false})=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(label,style:TextStyle(color:dark?SpColors.onNightSoft:SpColors.ink2,fontSize:11)),
    const SizedBox(height:4),
    FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text(money(amount),style:moneyStyle(size:15,color:dark?Colors.white:SpColors.ink))),
  ]);
  Widget _outlet(AgencyOutlet o){
    final active=o.id==network.active.id;
    return Card(margin:const EdgeInsets.only(bottom:10),child:Padding(padding:const EdgeInsets.all(12),child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          const Icon(Icons.storefront_outlined,color:SpColors.teal,size:23),const SizedBox(width:9),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(o.name,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:15)),
            Text(active?'Current outlet':'Separate outlet workspace',style:const TextStyle(fontSize:11,color:SpColors.ink2)),
          ])),
          TextButton(onPressed:()=>Navigator.pop(context,o.id),child:Text(active?'Open':'Switch')),
        ]),
        const Divider(height:18),
        Row(children:[Expanded(child:_metric('Electronic float',o.scope.totalFloat)),
          Expanded(child:_metric('Physical cash',o.scope.cash))]),
        const SizedBox(height:7),
        Text(widget.hidden?'Financial activity hidden':o.scope.connected.length.toString()+' linked accounts · '+o.scope.pendingCount.toString()+' open transactions',
          style:const TextStyle(color:SpColors.ink2,fontSize:11)),
        if(o.canRecordOpening&&!widget.hidden)Align(alignment:Alignment.centerLeft,child:TextButton(
          onPressed:o.scope.dataAvailable?()=>_opening(o):null,child:const Text('Set opening test position'))),
        ExpansionTile(tilePadding:EdgeInsets.zero,childrenPadding:EdgeInsets.zero,
          title:Text('Team · '+o.assignments.length.toString(),style:const TextStyle(fontSize:13,fontWeight:FontWeight.w700)),
          subtitle:const Text('Planned assignments only',style:TextStyle(fontSize:11)),
          children:[
            for(final a in o.assignments)ListTile(contentPadding:EdgeInsets.zero,dense:true,
              leading:const Icon(Icons.person_outline),title:Text(widget.hidden?'Test operator':a.reference),subtitle:Text(a.role.label+' · not provisioned'),
              trailing:IconButton(tooltip:'Remove assignment',onPressed:()=>_remove(o,a),icon:const Icon(Icons.close,size:18))),
            Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:()=>_assign(o),
              icon:const Icon(Icons.person_add_alt_1,size:17),label:const Text('Assign operator'))),
          ]),
        if(o.scope.connected.isEmpty)const Text('Apply or connect a provider in this outlet before operating.',
          style:TextStyle(fontSize:11,color:SpColors.ink2)),
      ],
    )));
  }
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:SpColors.ground,
    appBar:AppBar(title:const Text('Agency network')),
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),
      child:ListView(padding:const EdgeInsets.all(16),children:[
        Row(children:[Expanded(child:Text('Your outlets',style:Theme.of(context).textTheme.titleLarge)),
          FilledButton.icon(onPressed:_create,icon:const Icon(Icons.add,size:18),label:const Text('Add outlet'))]),
        const SizedBox(height:8),
        Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:SpColors.night,borderRadius:BorderRadius.circular(16)),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Network overview',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w800)),
            const SizedBox(height:12),
            Row(children:[Expanded(child:_metric('Total float',network.totalFloat,dark:true)),const SizedBox(width:8),
              Expanded(child:_metric('Physical cash',network.totalCash,dark:true))]),
            const Divider(color:Color(0x30FFFFFF),height:20),
            Row(children:[Expanded(child:_metric('Transaction volume',network.volume,dark:true)),
              Text(network.outlets.length.toString()+' outlets',style:const TextStyle(color:SpColors.onNightSoft,fontSize:12))]),
            const SizedBox(height:7),
            const Text('Combined reporting only. Funds are not pooled.',style:TextStyle(color:SpColors.onNightSoft,fontSize:11)),
          ])),
        const SizedBox(height:12),
        const Text('Optional expansion for Wakala. Local preview only: provider outlet approval, employee access and subscriptions are not connected.',
          style:TextStyle(color:SpColors.ink2,fontSize:12)),
        const SizedBox(height:12),
        for(final o in network.outlets)_outlet(o),
      ])))));
}

class _OutletNameDialog extends StatefulWidget{
  const _OutletNameDialog();
  @override State<_OutletNameDialog> createState()=>_OutletNameDialogState();
}
class _OutletNameDialogState extends State<_OutletNameDialog>{
  final form=GlobalKey<FormState>();
  final name=TextEditingController();
  @override void dispose(){name.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Add an outlet'),
    content:Form(key:form,child:TextFormField(controller:name,maxLength:40,textCapitalization:TextCapitalization.words,
      decoration:const InputDecoration(labelText:'Outlet name',hintText:'e.g. Mikocheni'),
      validator:(v)=>v==null||v.trim().length<2?'Enter an outlet name':null)),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,name.text.trim());},child:const Text('Create outlet'))]);
}

class _OpeningDialog extends StatefulWidget{
  const _OpeningDialog();
  @override State<_OpeningDialog> createState()=>_OpeningDialogState();
}
class _OpeningDialogState extends State<_OpeningDialog>{
  final cash=TextEditingController(text:'0'),reserve=TextEditingController(text:'0');
  final form=GlobalKey<FormState>();
  @override void dispose(){cash.dispose();reserve.dispose();super.dispose();}
  String? validate(String? value){final n=int.tryParse(value??'');return n==null||n<0||n>1000000000?'Enter a valid test amount':null;}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Set opening test position'),
    content:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Local fixture only. This does not transfer, deposit or verify actual capital.'),
      const SizedBox(height:12),
      TextFormField(controller:cash,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
        decoration:const InputDecoration(labelText:'Test physical cash (TZS)'),validator:validate),
      const SizedBox(height:10),
      TextFormField(controller:reserve,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
        decoration:const InputDecoration(labelText:'Test funding reserve (TZS)'),validator:validate),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,(int.parse(cash.text),int.parse(reserve.text)));},child:const Text('Confirm test setup'))]);
}

class _AssignmentDialog extends StatefulWidget{
  const _AssignmentDialog();
  @override State<_AssignmentDialog> createState()=>_AssignmentDialogState();
}
class _AssignmentDialogState extends State<_AssignmentDialog>{
  final form=GlobalKey<FormState>(),reference=TextEditingController();
  var role=OutletRole.operator;
  @override void dispose(){reference.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Assign operator'),
    content:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Record a planned test assignment. No employee login or provider permission is issued.'),
      const SizedBox(height:12),
      TextFormField(controller:reference,decoration:const InputDecoration(labelText:'Sample reference',hintText:'SAMPLE-OPERATOR-01'),
        validator:(v)=>RegExp(r'^SAMPLE-[A-Z0-9-]{1,30}$').hasMatch((v??'').trim().toUpperCase())?null:'Use a SAMPLE-reference'),
      const SizedBox(height:10),
      DropdownButtonFormField<OutletRole>(initialValue:role,decoration:const InputDecoration(labelText:'Planned role'),
        items:OutletRole.values.map((r)=>DropdownMenuItem(value:r,child:Text(r.label))).toList(),
        onChanged:(v){if(v!=null)setState(()=>role=v);}),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,SampleOperatorAssignment(reference.text,role));},child:const Text('Save assignment'))]);
}
