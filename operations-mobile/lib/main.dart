import 'package:flutter/material.dart';
import 'core/theme.dart';
import 'operations/workspace.dart';
import 'operations/api.dart';
import 'operations/device_sessions.dart';
import 'operations/browser_auth.dart';
import 'operations/preview.dart';
import 'operations/connectivity.dart';
import 'operations/provider_connection.dart';
import 'operations/provider_connection_ui.dart';
import 'widgets/common.dart';
import 'widgets/intro_splash.dart';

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
          initialBusinessLinks:_setup!.business,
          initialEnvironment:_setup!.environment),
  );
}

class _SampleSetup {
  _SampleSetup(this.workspace,Map<String,SampleProviderSnapshot> agency,
    Map<String,SampleProviderSnapshot> business,this.environment)
    :agency=Map.unmodifiable(agency),business=Map.unmodifiable(business);
  final WorkspaceType workspace;
  final Map<String,SampleProviderSnapshot> agency,business;
  final SampleEnvironment environment;
}

class _Welcome extends StatefulWidget {
  const _Welcome({required this.onComplete});
  final ValueChanged<_SampleSetup> onComplete;
  @override
  State<_Welcome> createState()=>_WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  int step=0;
  WorkspaceType? selected;
  final agency=OperationsPreview();
  final business=OperationsPreview(wakala:false);
  final Map<String,SampleProviderSnapshot> agencyLinks={},businessLinks={};
  SampleEnvironment environment=SampleEnvironment.withBundle;
  final DateTime startedAt=DateTime.now();
  bool get useAgency=>selected==WorkspaceType.wakala||selected==WorkspaceType.both;
  bool get useBusiness=>selected==WorkspaceType.business||selected==WorkspaceType.both;
  bool get canContinue=>selected!=null&&(!useAgency||agencyLinks.isNotEmpty)&&(!useBusiness||businessLinks.isNotEmpty);
  String get roleName=>switch(selected){
    WorkspaceType.wakala=>'Wakala',
    WorkspaceType.business=>'Business',
    WorkspaceType.both=>'Wakala & Business',
    null=>'Choose workspace',
  };
  void _next(){
    if(step==0&&selected!=null){setState(()=>step=1);return;}
    if(step==1&&canContinue){setState(()=>step=2);return;}
    if(step==2&&canContinue)widget.onComplete(_SampleSetup(selected!,useAgency?agencyLinks:<String,SampleProviderSnapshot>{},useBusiness?businessLinks:<String,SampleProviderSnapshot>{},environment));
  }
  Widget _role(WorkspaceType type,IconData icon,String title,String subtitle)=>Padding(
    padding:const EdgeInsets.only(bottom:12),
    child:SpCard(onTap:()=>setState(()=>selected=type),child:ListTile(
      leading:Icon(icon),
      title:Text(title),subtitle:Text(subtitle),
      trailing:Icon(selected==type?Icons.check_circle_rounded:Icons.radio_button_unchecked_rounded,
        color:selected==type?SpColors.teal:SpColors.inkMuted),
    )),
  );
  Future<void> _connect(OperationsPreview scope,SampleAccount account,Map<String,SampleProviderSnapshot> links)async{
    final result=await showSampleProviderConnection(context,fixture:scope.providerFixture(account),channel:()=>environment.channel);
    if(mounted&&result!=null)setState(()=>links[account.id]=result);
  }
  List<Widget> _accounts(OperationsPreview scope,Map<String,SampleProviderSnapshot> links,String heading)=>[
    const SizedBox(height:20),
    Text(heading,style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:8),
    SpCard(child:Column(children:[
      for(final a in scope.accounts)ListTile(
        contentPadding:EdgeInsets.zero,
        leading:Icon(links.containsKey(a.id)?Icons.check_circle_outline:Icons.account_balance_wallet_outlined,
          color:links.containsKey(a.id)?SpColors.positive:SpColors.inkMuted),
        title:Text(a.provider),subtitle:Text(a.label),
        trailing:TextButton(
          onPressed:links.containsKey(a.id)?()=>setState(()=>links.remove(a.id)):
            (environment.channel?.carriesHttps??false)?()=>_connect(scope,a,links):null,
          child:Text(links.containsKey(a.id)?'Remove':'Connect')),
      ),
    ])),
    if(links.isEmpty)const Padding(padding:EdgeInsets.only(top:8),
      child:Text('Connect at least one existing sample account.',style:TextStyle(color:SpColors.warning))),
  ];
  Widget _summary(String title,Map<String,SampleProviderSnapshot> links)=>SpCard(child:Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:Theme.of(context).textTheme.titleMedium),
      for(final snapshot in links.values)...[
        const SizedBox(height:12),
        Row(children:[
          const Icon(Icons.check_circle_outline,color:SpColors.positive,size:18),
          const SizedBox(width:8),
          Expanded(child:Text(snapshot.fixture.provider+' · '+snapshot.fixture.label)),
        ]),
        SampleProviderDetails(snapshot:snapshot),
      ],
    ],
  ));
  @override
  Widget build(BuildContext context)=>GradientBackground(child:Scaffold(
    body:SafeArea(child:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:480),
      child:ListView(padding:const EdgeInsets.fromLTRB(24,32,24,24),children:[
        const SurePesaLogo(size:30),
        const SizedBox(height:24),
        Row(children:[
          if(step>0)IconButton(tooltip:'Previous step',onPressed:()=>setState(()=>step--),icon:const Icon(Icons.arrow_back_rounded)),
          Text('Step ${step+1} of 3',style:const TextStyle(color:SpColors.ink2,fontWeight:FontWeight.w600)),
          const Spacer(),
          const Text('Sample setup',style:TextStyle(color:SpColors.warning)),
        ]),
        const SizedBox(height:8),
        LinearProgressIndicator(value:(step+1)/3,borderRadius:BorderRadius.circular(8)),
        const SizedBox(height:28),
        AnimatedSwitcher(duration:const Duration(milliseconds:220),child:Column(
          key:ValueKey(step),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            if(step==0)...[
              Text('Welcome to SurePesa',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              const Text('Choose how you want to run your financial operations.',style:TextStyle(color:SpColors.ink2,fontSize:16,height:1.4)),
              const SizedBox(height:24),
              _role(WorkspaceType.business,Icons.storefront_rounded,'I run a business','Accept payments, collections and settlement records'),
              _role(WorkspaceType.wakala,Icons.point_of_sale_rounded,'I am a Wakala','Cash services, bills, float and agency operations'),
              _role(WorkspaceType.both,Icons.dashboard_rounded,'I do both','Two separate workspaces in one app'),
            ],
            if(step==1)...[
              Text('Connect existing accounts',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              const Text('Use your existing phone and account. Try one provider first; add the rest when you need them. No real credentials in this preview.'),
              const SizedBox(height:12),
              Text('Test connection environment',style:Theme.of(context).textTheme.titleSmall),
              DropdownButton<SampleEnvironment>(value:environment,isExpanded:true,
                items:SampleEnvironment.values.map((v)=>DropdownMenuItem(value:v,child:Text(v.label))).toList(),
                onChanged:(v){if(v!=null)setState(()=>environment=v);}),
              if(!(environment.channel?.carriesHttps??false))
                const Text('Initial sample linking requires data or zero-rated data. USSD transactions are separate from enrollment.',style:TextStyle(color:SpColors.warning,fontSize:12)),
              if(useAgency)..._accounts(agency,agencyLinks,'Wakala accounts'),
              if(useBusiness)..._accounts(business,businessLinks,'Business accounts'),
            ],
            if(step==2)...[
              Text('You’re ready to try SurePesa',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              Text(roleName,style:Theme.of(context).textTheme.titleLarge),
              const SizedBox(height:16),
              if(useAgency)...[_summary('Wakala',agencyLinks),const SizedBox(height:12)],
              if(useBusiness)...[_summary('Business',businessLinks),const SizedBox(height:12)],
              if(selected==WorkspaceType.both)const Text('Switch between workspaces from your dashboard. Their balances and transaction histories remain separate.'),
              const SizedBox(height:12),
              Text('Sample setup elapsed: '+DateTime.now().difference(startedAt).inSeconds.toString()+' seconds. The 5–10 minute live onboarding goal still needs field validation.'),
              const Text('Sample verification only. Real sign-in, KYC, provider authorization and synchronization have not been exercised against live providers.'),
            ],
          ],
        )),
        const SizedBox(height:24),
        FilledButton(onPressed:step==0?(selected!=null?_next:null):(canContinue?_next:null),child:Text(step==2?'Open sample workspace':'Continue')),
        const SizedBox(height:16),
        const Text('SANDBOX PREVIEW · Synthetic data only. Never enter real credentials or provider PINs.',style:TextStyle(color:SpColors.warning,fontSize:12,height:1.4)),
      ]),
    ))),
  ));
}
