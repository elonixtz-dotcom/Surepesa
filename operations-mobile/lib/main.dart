import 'package:flutter/material.dart';
import 'core/theme.dart';
import 'operations/workspace.dart';
import 'operations/api.dart';
import 'operations/device_sessions.dart';
import 'operations/browser_auth.dart';
import 'operations/preview.dart';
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
          initialAgencyAccounts: _setup!.agency,
          initialBusinessAccounts: _setup!.business),
  );
}

class _SampleSetup {
  _SampleSetup(this.workspace,Set<String> agency,Set<String> business)
    : agency=Set.unmodifiable(agency),business=Set.unmodifiable(business);
  final WorkspaceType workspace;
  final Set<String> agency,business;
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
  late final Set<String> agencyIds=agency.connected.map((a)=>a.id).toSet();
  late final Set<String> businessIds=business.connected.map((a)=>a.id).toSet();
  bool get useAgency=>selected==WorkspaceType.wakala||selected==WorkspaceType.both;
  bool get useBusiness=>selected==WorkspaceType.business||selected==WorkspaceType.both;
  bool get canContinue=>selected!=null&&(!useAgency||agencyIds.isNotEmpty)&&(!useBusiness||businessIds.isNotEmpty);
  String get roleName=>switch(selected){
    WorkspaceType.wakala=>'Wakala',
    WorkspaceType.business=>'Business',
    WorkspaceType.both=>'Wakala & Business',
    null=>'Choose workspace',
  };
  void _next(){
    if(step==0&&selected!=null){setState(()=>step=1);return;}
    if(step==1&&canContinue){setState(()=>step=2);return;}
    if(step==2&&canContinue)widget.onComplete(_SampleSetup(selected!,useAgency?agencyIds:<String>{},useBusiness?businessIds:<String>{}));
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
  List<Widget> _accounts(OperationsPreview scope,Set<String> ids,String heading)=>[
    const SizedBox(height:20),
    Text(heading,style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:8),
    SpCard(child:Column(children:[
      for(final account in scope.accounts)
        CheckboxListTile(contentPadding:EdgeInsets.zero,
          value:ids.contains(account.id),
          title:Text(account.provider),subtitle:Text(account.label),
          controlAffinity:ListTileControlAffinity.trailing,
          onChanged:(value)=>setState((){if(value==true){ids.add(account.id);}else{ids.remove(account.id);}})),
    ])),
    if(ids.isEmpty)const Padding(padding:EdgeInsets.only(top:8),child:Text('Choose at least one sample account.',style:TextStyle(color:SpColors.warning))),
  ];
  Widget _summary(String title,OperationsPreview scope,Set<String> ids)=>SpCard(child:Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),
      for(final a in scope.accounts.where((a)=>ids.contains(a.id)))
        Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[
          const Icon(Icons.check_circle_outline,size:18,color:SpColors.positive),
          const SizedBox(width:8),Expanded(child:Text('${a.provider} · ${a.label}')),
        ])),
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
              Text('Set up your workspaces',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              const Text('Choose synthetic accounts for each workspace. You can change them later in Connect. No real accounts are linked.'),
              if(useAgency)..._accounts(agency,agencyIds,'Wakala accounts'),
              if(useBusiness)..._accounts(business,businessIds,'Business accounts'),
            ],
            if(step==2)...[
              Text('Review your setup',style:Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height:10),
              Text(roleName,style:Theme.of(context).textTheme.titleLarge),
              const SizedBox(height:16),
              if(useAgency)...[_summary('Wakala',agency,agencyIds),const SizedBox(height:12)],
              if(useBusiness)...[_summary('Business',business,businessIds),const SizedBox(height:12)],
              if(selected==WorkspaceType.both)const Text('Switch between workspaces from your dashboard. Their balances and transaction histories remain separate.'),
              const SizedBox(height:12),
              const Text('This opens a local sample workspace, not a verified account. Real sign-in, registration, identity checks and provider authorization are not connected.'),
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
