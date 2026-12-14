import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import 'api.dart';
import 'connected_workspace.dart';

class SandboxDeviceSession {
  SandboxDeviceSession.fromJson(Map<String,dynamic> row)
    :id=OperationsApi.requireUuid(row['id'] as String),
      platform=row['platform'] as String,state=row['state'] as String,
      current=row['current'] as bool,
      enrolledAt=DateTime.parse(row['enrolledAt'] as String),
      expiresAt=DateTime.parse(row['expiresAt'] as String){
    if(!['WEB','ANDROID','IOS','OTHER'].contains(platform)||
       !['ACTIVE','REVOKED','EXPIRED'].contains(state)||!expiresAt.isAfter(enrolledAt)){
      throw const FormatException('Invalid sample session');
    }
  }
  final String id,platform,state;
  final bool current;
  final DateTime enrolledAt,expiresAt;
  String get label=>switch(platform){
    'WEB'=>'Web browser','ANDROID'=>'Android','IOS'=>'iOS',_=>'Other platform',
  };
  static SandboxDeviceSession parseCurrent(Map<String,dynamic> response){
    final result=SandboxDeviceSession.fromJson(Map<String,dynamic>.from(response['session'] as Map));
    if(!result.current||result.state!='ACTIVE')throw const FormatException('Session unavailable');
    return result;
  }
}

SamplePlatform _platform(){
  if(kIsWeb)return SamplePlatform.web;
  return switch(defaultTargetPlatform){
    TargetPlatform.android=>SamplePlatform.android,
    TargetPlatform.iOS=>SamplePlatform.ios,
    _=>SamplePlatform.other,
  };
}

/// Entry gate for an externally verified sandbox login. This never captures
/// a password or OTP, and never treats a local role toggle as authentication.
class ConnectedSessionGate extends StatefulWidget {
  const ConnectedSessionGate({super.key,required this.api,this.onSignOut});
  final OperationsApi api;
  final VoidCallback? onSignOut;
  @override
  State<ConnectedSessionGate> createState()=>_ConnectedSessionGateState();
}
class _ConnectedSessionGateState extends State<ConnectedSessionGate>{
  bool _busy=true,_active=false,_needsEnrollment=false;
  String _message='';
  @override
  void initState(){super.initState();_check();}
  Future<void> _check({bool enroll=false})async{
    if(!mounted)return;
    setState((){_busy=true;_active=false;_needsEnrollment=false;_message='';});
    try{
      final response=enroll?await widget.api.enrollSession(_platform()):await widget.api.sessionStatus();
      SandboxDeviceSession.parseCurrent(response);
      if(mounted)setState(()=>_active=true);
    }on OperationsApiException catch(e){
      if(mounted)setState((){
        _needsEnrollment=e.kind==ApiFailure.sessionRequired;
        _message=_needsEnrollment
          ?'This issuer session is not active. Register only after a fresh approved test sign-in. Revoked sessions cannot be reopened.'
          :'Session status unavailable. Check the connection and refresh. Do not submit financial operations.';
      });
    }catch(_){
      if(mounted)setState(()=>_message='Could not verify sandbox session.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context){
    if(_active)return ConnectedOperationsDashboard(api:widget.api,onSessionEnded:widget.onSignOut??()=>_check(),onSignOut:widget.onSignOut);
    return GradientBackground(child:Scaffold(
      appBar:AppBar(title:const SurePesaLogo(onDark:true,size:24)),
      body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:480),
        child:ListView(padding:const EdgeInsets.all(24),children:[
          const Icon(Icons.verified_user_outlined,size:52,color:SpColors.teal),
          const SizedBox(height:20),
          Text('Secure sample session',style:Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height:12),
          const Text('Sandbox only. A verified identity-provider login is required. This screen does not authenticate a user by itself.'),
          const SizedBox(height:16),
          if(_busy)const LinearProgressIndicator()else...[
            Text(_message,style:const TextStyle(color:SpColors.warning)),
            const SizedBox(height:16),
            if(_needsEnrollment)...[
              FilledButton(onPressed:()=>_check(enroll:true),child:const Text('Register verified test session')),
              const SizedBox(height:8),
            ],
            OutlinedButton(onPressed:()=>_check(),child:const Text('Refresh session status')),
            if(widget.onSignOut!=null)TextButton(onPressed:widget.onSignOut,child:const Text('Back to sign in')),
          ],
        ]),
      ))),
    ));
  }
}

class DeviceSessionsPage extends StatefulWidget {
  const DeviceSessionsPage({super.key,required this.api});
  final OperationsApi api;
  @override
  State<DeviceSessionsPage> createState()=>_DeviceSessionsPageState();
}
class _DeviceSessionsPageState extends State<DeviceSessionsPage>{
  List<SandboxDeviceSession> _sessions=const [];
  bool _busy=true;
  String? _error;
  @override
  void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(!mounted)return;
    setState((){_busy=true;_sessions=const [];_error=null;});
    try{
      final response=await widget.api.deviceSessions();
      final rows=(response['sessions'] as List).map((r)=>SandboxDeviceSession.fromJson(Map<String,dynamic>.from(r as Map))).toList();
      if(rows.where((r)=>r.current&&r.state=='ACTIVE').length!=1||
        rows.map((r)=>r.id).toSet().length!=rows.length)throw const FormatException();
      if(mounted)setState(()=>_sessions=rows);
    }catch(_){
      if(mounted)setState(()=>_error='Could not verify device sessions. Refresh or sign in again through the approved identity provider.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _revoke(SandboxDeviceSession s)async{
    if(_busy||s.state!='ACTIVE')return;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(s.current?'End this sample session?':'Revoke this other session?'),
      content:Text(s.current
        ?'This ends access to the sandbox from the current issuer session. Any unfinished transactions must be reconciled after signing in again.'
        :'This blocks subsequent authenticated API requests from the selected issuer session. A fresh verified sign-in is required. Already accepted requests may finish. Review transaction records.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Revoke sample session'))],
    ));
    if(!mounted||confirmed!=true||_busy)return;
    setState((){_busy=true;_sessions=const [];_error=null;});
    try{
      final response=await widget.api.revokeSession(s.id);
      final result=SandboxDeviceSession.fromJson(Map<String,dynamic>.from(response['session'] as Map));
      if(result.id!=s.id||result.state!='REVOKED')throw const FormatException();
      if(!mounted)return;
      if(s.current){Navigator.pop(context,true);return;}
      await _load();
    }catch(_){
      if(mounted)setState((){_busy=false;_error='Revocation not confirmed. Refresh session status before retrying. Remote revocation requires a fresh identity-provider sign-in.';});
    }
  }
  @override
  Widget build(BuildContext context)=>GradientBackground(child:Scaffold(
    appBar:AppBar(title:const Text('Account & sessions'),actions:[
      IconButton(tooltip:'Refresh sessions',onPressed:_busy?null:_load,icon:const Icon(Icons.refresh)),
    ]),
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:650),
      child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('SANDBOX · Device labels describe issuer sessions, not verified physical hardware.',style:TextStyle(color:SpColors.warning,fontSize:12)),
        const SizedBox(height:16),
        const SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Lost your phone?',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
          SizedBox(height:8),
          Text('Sign in through the approved identity provider on your replacement device. Register the new session, then revoke the old session here after a fresh verified sign-in. Existing server records belong to your verified identity. No provider PIN is needed.'),
          SizedBox(height:8),
          Text('This revokes SUREPESA sandbox access, not the underlying SIM, bank account or identity-provider session. Contact the relevant provider separately if needed.'),
        ])),
        const SizedBox(height:16),
        if(_busy)const LinearProgressIndicator()else if(_error!=null)...[
          SpCard(child:Text(_error!,style:const TextStyle(color:SpColors.warning))),
          const SizedBox(height:12),
          FilledButton(onPressed:_load,child:const Text('Refresh session status')),
        ]else for(final s in _sessions)...[
          SpCard(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(s.label+(s.current?' · This session':''),style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:6),
            Text('Status: '+s.state),
            Text('Registered: '+DateFormat('dd MMM yyyy HH:mm').format(s.enrolledAt.toLocal())),
            Text('Expires: '+DateFormat('dd MMM yyyy HH:mm').format(s.expiresAt.toLocal())),
            if(s.state=='ACTIVE')TextButton(onPressed:()=>_revoke(s),child:Text(s.current?'End current session':'Revoke other session')),
          ])),
          const SizedBox(height:10),
        ],
      ]),
    ))),
  ));
}
