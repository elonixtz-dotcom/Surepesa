import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'core/theme.dart';
import 'operations/workspace.dart';
import 'operations/api.dart';
import 'operations/device_sessions.dart';
import 'operations/browser_auth.dart';
import 'operations/business_site_stub.dart'
    if (dart.library.js_interop) 'operations/business_site_web.dart';
import 'operations/preview.dart';
import 'operations/connectivity.dart';
import 'operations/provider_connection.dart';
import 'operations/provider_connection_ui.dart';
import 'operations/provider_mark.dart';
import 'operations/agency_applications.dart';
import 'operations/agency_applications_ui.dart';
import 'widgets/common.dart';
import 'widgets/intro_splash.dart';
import 'widgets/prism_journey.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OperationsPreviewApp());
}

class OperationsPreviewApp extends StatefulWidget {
  const OperationsPreviewApp({super.key,this.connectedApi});
  /// An approved identity integration must create a new API per session and
  /// clear this value when signing out. Never obtain tokens from UI text fields.
  final OperationsApi? connectedApi;
  @override
  State<OperationsPreviewApp> createState() => _OperationsPreviewAppState();
}

class _OperationsPreviewAppState extends State<OperationsPreviewApp> {
  bool _introFinished = false;
  _SampleSetup? _setup;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SurePesa',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    home: !_introFinished
      ? IntroSplash(onFinished: () {
          if (mounted) setState(() => _introFinished = true);
        })
      : widget.connectedApi != null
        ? ConnectedSessionGate(key:ObjectKey(widget.connectedApi),api:widget.connectedApi!)
        : const String.fromEnvironment('OPS_CONNECTED_ORIGIN')!=''
        ? const ConnectedBrowserAuth(originSetting:String.fromEnvironment('OPS_CONNECTED_ORIGIN'))
        : _setup == null
        ? _Welcome(onComplete: (value) => setState(() => _setup = value))
        : OperationsWorkspace(workspace: _setup!.workspace,
          initialAgencyLinks:_setup!.agency,
          initialAgencyPreview:_setup!.agencyPreview,agencyApplications:_setup!.applications,
          initialBusinessLinks:_setup!.business,
          initialEnvironment:_setup!.environment),
  );
}

class _SampleSetup {
  _SampleSetup(this.workspace,Map<String,SampleProviderSnapshot> agency,
    Map<String,SampleProviderSnapshot> business,this.environment,this.agencyPreview,this.applications)
    :agency=Map.unmodifiable(agency),business=Map.unmodifiable(business);
  final WorkspaceType workspace;
  final Map<String,SampleProviderSnapshot> agency,business;
  final SampleEnvironment environment;
  final OperationsPreview agencyPreview;
  final AgencyApplications applications;
}

class _Welcome extends StatefulWidget {
  const _Welcome({required this.onComplete});
  final ValueChanged<_SampleSetup> onComplete;
  @override
  State<_Welcome> createState()=>_WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  static const _businessSite = String.fromEnvironment('OPS_BUSINESS_WEB_URL');
  bool get _hasBusinessSite => kIsWeb && _businessSite.isNotEmpty;
  int step=0;
  bool backwards=false;
  bool connecting=false;
  WorkspaceType? selected;
  final agency=OperationsPreview();
  final applications=AgencyApplications();
  final business=OperationsPreview(wakala:false);
  final Map<String,SampleProviderSnapshot> agencyLinks={},businessLinks={};
  SampleEnvironment environment=SampleEnvironment.withBundle;
  final DateTime startedAt=DateTime.now();
  bool get useAgency=>selected==WorkspaceType.wakala||selected==WorkspaceType.both;
  bool get useBusiness=>selected==WorkspaceType.business||selected==WorkspaceType.both;
  bool get canContinue=>selected!=null&&(!useAgency||agencyLinks.isNotEmpty||applications.records.isNotEmpty)&&(!useBusiness||businessLinks.isNotEmpty);
  void _next(){
    if(step==0&&selected!=null){setState((){backwards=false;step=1;});return;}
    if(step==1&&canContinue){
      debugPrint('SUREPESA sample setup seconds: '+DateTime.now().difference(startedAt).inSeconds.toString());
      if(useAgency&&!agencyLinks.values.any((s)=>!s.fixture.newAgency)){
        agency.cash=0;agency.refillReserve=0;
      }
      widget.onComplete(_SampleSetup(selected!,useAgency?agencyLinks:<String,SampleProviderSnapshot>{},
        useBusiness?businessLinks:<String,SampleProviderSnapshot>{},environment,agency,applications));
    }
  }
  Widget _role(WorkspaceType type,IconData icon,String title,String subtitle,{VoidCallback? open})=>Padding(
    padding:const EdgeInsets.only(bottom:12),
    child:SpCard(onTap:open??()=>setState(()=>selected=type),child:ListTile(
      leading:Icon(icon),
      title:Text(title),subtitle:Text(subtitle),
      trailing:Icon(open!=null?Icons.open_in_browser_rounded:selected==type?Icons.check_circle_rounded:Icons.radio_button_unchecked_rounded,
        color:selected==type?SpColors.teal:SpColors.inkMuted),
    )),
  );
  Future<void> _connect(OperationsPreview scope,SampleAccount account,Map<String,SampleProviderSnapshot> links)async{
    if(connecting)return;
    setState(()=>connecting=true);
    try{
      final result=await showSampleProviderConnection(context,fixture:scope.providerFixture(account),channel:()=>environment.channel);
      if(!mounted||result==null)return;
      setState(()=>links[account.id]=result);
      if(canContinue)_next();
    }finally{if(mounted)setState(()=>connecting=false);}
  }
  Future<void> _apply()async{
    if(connecting)return;
    setState(()=>connecting=true);
    agency.environment=environment;
    try{
      await openAgencyApplications(context,scope:agency,store:applications);
      if(mounted)setState((){
        for(final a in agency.accounts.where((a)=>a.newAgency&&a.connected&&a.providerSnapshot!=null)){
          agencyLinks[a.id]=a.providerSnapshot!;
        }
      });
    }finally{if(mounted)setState(()=>connecting=false);}
  }
  List<Widget> _accounts(OperationsPreview scope,Map<String,SampleProviderSnapshot> links,String heading)=>[
    const SizedBox(height:14),
    Text(heading,style:Theme.of(context).textTheme.titleMedium),
    const SizedBox(height:8),
    for(final a in scope.accounts.take(4))
      Padding(padding:const EdgeInsets.only(bottom:6),child:SpCard(padding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
        child:ListTile(contentPadding:EdgeInsets.zero,dense:true,
          leading:ProviderMark(a.provider),title:Text(a.provider),
          subtitle:Text(a.label,maxLines:1,overflow:TextOverflow.ellipsis),
          trailing:Icon(links.containsKey(a.id)?Icons.check_circle:Icons.chevron_right,
            color:links.containsKey(a.id)?SpColors.positive:SpColors.inkMuted),
          onTap:links.containsKey(a.id)?null:(environment.channel?.carriesHttps??false)?()=>_connect(scope,a,links):null))),
    ExpansionTile(tilePadding:EdgeInsets.zero,title:const Text('Other providers'),
      children:[for(final a in scope.accounts.skip(4))ListTile(
        contentPadding:EdgeInsets.zero,leading:ProviderMark(a.provider),title:Text(a.provider),
        subtitle:Text(a.label),trailing:Icon(links.containsKey(a.id)?Icons.check_circle:Icons.chevron_right),
        onTap:links.containsKey(a.id)?null:(environment.channel?.carriesHttps??false)?()=>_connect(scope,a,links):null)]),
  ];
  @override
  Widget build(BuildContext context)=>Scaffold(backgroundColor:SpColors.ground,
    body:PrismScene(stage:step,child:SafeArea(child:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:480),
      child:ListView(padding:const EdgeInsets.fromLTRB(24,32,24,24),children:[
        const SurePesaLogo(size:30),
        const SizedBox(height:24),
        Row(children:[
          if(step>0)IconButton(tooltip:'Previous step',onPressed:connecting?null:()=>setState((){backwards=true;step--;}),icon:const Icon(Icons.arrow_back_rounded)),
          Text('Step ${step+1} of 2',style:const TextStyle(color:SpColors.ink2,fontWeight:FontWeight.w600)),
          const Spacer(),
          if(step==0)const Text('Preview',style:TextStyle(color:SpColors.warning)),
        ]),
        const SizedBox(height:8),
        JourneyStations(labels:const ['Workspace','Connect'],active:step),
        const SizedBox(height:28),
        JourneyTransition(backwards:backwards,child:Column(
          key:ValueKey(step),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            if(step==0)...[
              Text('Welcome to SurePesa',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              const Text('Choose how you work.',style:TextStyle(color:SpColors.ink2,fontSize:16,height:1.4)),
              const SizedBox(height:10),
              const Text('Preview mode · No real accounts or payments.',style:TextStyle(color:SpColors.warning,fontSize:12)),
              const SizedBox(height:24),
              _role(WorkspaceType.business,Icons.storefront_rounded,'I run a business',
                _hasBusinessSite?'Open the SurePesa Business website':'Accept payments, collections and settlement records',
                open:_hasBusinessSite?()=>openBusinessSite(_businessSite):null),
              _role(WorkspaceType.wakala,Icons.point_of_sale_rounded,'I am a Wakala','Cash services, bills, float and agency operations'),
              if(!_hasBusinessSite)_role(WorkspaceType.both,Icons.dashboard_rounded,'I do both','Two separate workspaces in one app'),
            ],
            if(step==1)...[
              Text(useAgency?'Apply or connect':'Connect one account',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:8),
              Text(useAgency?'Apply for a new agency or connect an existing one. Transactions need an activated account.':'Connect at least one provider to get started. Add the others later.',style:const TextStyle(color:SpColors.ink2)),
              if(useAgency)...[
                const SizedBox(height:14),
                SpCard(onTap:connecting?null:_apply,child:Row(children:[const Icon(Icons.person_add_alt_1,color:SpColors.teal),const SizedBox(width:10),
                  Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('New Wakala · Apply',style:TextStyle(fontWeight:FontWeight.w800)),
                    Text(applications.records.isEmpty?'No agency account needed to apply':applications.records.length.toString()+' sample application(s)',style:const TextStyle(fontSize:12,color:SpColors.ink2))])),const Icon(Icons.chevron_right)])),
              ],
              if(useAgency&&agencyLinks.isEmpty)..._accounts(agency,agencyLinks,'Existing Wakala · Connect'),
              if(useAgency&&agencyLinks.isNotEmpty)const ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.check_circle,color:SpColors.positive),title:Text('Wakala connected')),
              if(useBusiness&&businessLinks.isEmpty)..._accounts(business,businessLinks,'Business'),
              if(useBusiness&&businessLinks.isNotEmpty)const ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.check_circle,color:SpColors.positive),title:Text('Business connected')),
              ExpansionTile(tilePadding:EdgeInsets.zero,title:const Text('Test connectivity',style:TextStyle(fontSize:12,color:SpColors.inkMuted)),
                children:[DropdownButton<SampleEnvironment>(value:environment,isExpanded:true,
                  items:SampleEnvironment.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
                  onChanged:(v){if(v!=null)setState(()=>environment=v);}),
                  if(!(environment.channel?.carriesHttps??false))const Text('Linking requires a data route.',style:TextStyle(color:SpColors.warning,fontSize:12))]),
            ],
          ],
        )),
        const SizedBox(height:24),
        if(step==0)FilledButton(onPressed:selected!=null?_next:null,child:const Text('Continue')),
        if(step==1&&canContinue)FilledButton(onPressed:_next,child:const Text('Open workspace')),
      ]),
    )))),
  );
}
