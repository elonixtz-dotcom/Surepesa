import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../core/theme.dart';
import '../widgets/common.dart';
import 'api.dart';
import 'device_sessions.dart';

/// Adapts the existing SurePesa managed Neon Auth REST flow to a dedicated
/// same-origin sandbox. No stored tokens; the browser handles HttpOnly cookies.
class SandboxBrowserAuth {
  SandboxBrowserAuth({required this.origin,required this.transport});
  final Uri origin;
  final http.Client transport;
  String? _token;
  DateTime? _expires;
  int _generation=0;

  void clear(){_generation++;_token=null;_expires=null;}
  Future<Map<String,dynamic>> _request(String method,String path,{Map<String,dynamic>? body})async{
    final r=http.Request(method,origin.replace(path:path));
    r.followRedirects=false;
    r.headers['Accept']='application/json';
    if(body!=null){r.headers['Content-Type']='application/json';r.body=jsonEncode(body);}
    final response=await (()async=>http.Response.fromStream(await transport.send(r)))().timeout(const Duration(seconds:25));
    if(response.statusCode!=200)throw const FormatException('Sandbox authentication unavailable or invalid');
    final data=jsonDecode(response.body);
    if(data is! Map<String,dynamic>||data['sandbox']!=true)throw const FormatException('Invalid sandbox response');
    return data;
  }
  String _remember(Map<String,dynamic> data,int generation){
    final token=data['token'];
    if(token is! String||token.length>11990||generation!=_generation)throw const FormatException('Invalid session');
    final parts=token.split('.');
    if(parts.length!=3)throw const FormatException('Invalid JWT');
    final payload=jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    final exp=payload is Map?payload['exp']:null;
    if(exp is! int)throw const FormatException('Invalid JWT expiry');
    final expires=DateTime.fromMillisecondsSinceEpoch(exp*1000);
    if(!expires.isAfter(DateTime.now()))throw const FormatException('Expired JWT');
    // Decoding expiry only controls refresh timing. All trust decisions are
    // made by the server's cryptographic verification and live session check.
    _token=token;_expires=expires;return token;
  }
  Future<void> signIn(String email,String password)async{
    clear();
    final generation=_generation;
    _remember(await _request('POST','/auth/sign-in/email',body:{'email':email.trim(),'password':password}),generation);
  }
  Future<String?> token()async{
    if(_token!=null&&_expires!.isAfter(DateTime.now().add(const Duration(seconds:60))))return _token;
    final generation=_generation;
    return _remember(await _request('GET','/auth/token'),generation);
  }
  Future<void> signOut()async{
    clear();
    await _request('POST','/auth/sign-out',body:{});
  }
}

/// Opt-in only: production builds and ordinary Vercel previews do not contain
/// a configured connected origin. Misconfiguration is a closed state.
class ConnectedBrowserAuth extends StatefulWidget{
  const ConnectedBrowserAuth({super.key,required this.originSetting});
  final String originSetting;
  @override
  State<ConnectedBrowserAuth> createState()=>_ConnectedBrowserAuthState();
}
class _ConnectedBrowserAuthState extends State<ConnectedBrowserAuth>{
  SandboxBrowserAuth? _auth;
  OperationsApi? _api;
  final _email=TextEditingController(),_password=TextEditingController();
  final _form=GlobalKey<FormState>();
  bool _busy=false,_obscure=true;
  String? _message;
  @override
  void initState(){
    super.initState();
    final uri=Uri.tryParse(widget.originSetting);
    if(!kIsWeb||uri==null||uri.scheme!='https'||uri.host.isEmpty||uri.userInfo.isNotEmpty||
      (uri.path.isNotEmpty&&uri.path!='/')||uri.hasQuery||uri.hasFragment||uri.origin!=Uri.base.origin){
      _message='Connected sandbox requires its explicitly approved, same-origin HTTPS deployment.';
      return;
    }
    _auth=SandboxBrowserAuth(origin:Uri.parse(uri.origin),transport:http.Client());
    _restore();
  }
  void _activate(){
    final auth=_auth!;
    _api=OperationsApi(origin:auth.origin,token:auth.token,transport:auth.transport);
  }
  Future<void> _restore()async{
    setState(()=>_busy=true);
    try{
      await _auth!.token();
      if(mounted)setState(_activate);
    }catch(_){
      _auth?.clear();
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _signIn()async{
    if(_busy||_auth==null||!_form.currentState!.validate())return;
    setState((){_busy=true;_message=null;});
    try{
      await _auth!.signIn(_email.text,_password.text);
      if(mounted)setState(_activate);
    }catch(_){
      _auth?.clear();
      if(mounted)setState(()=>_message='Sign-in failed. Use an approved, verified Elonix sandbox identity.');
    }finally{
      _password.clear();
      if(mounted)setState(()=>_busy=false);
    }
  }
  Future<void> _signOut()async{
    if(_busy||_auth==null)return;
    setState((){_api=null;_busy=true;_message=null;});
    try{await _auth!.signOut();}
    catch(_){if(mounted)setState(()=>_message='Local access cleared. Remote sign-out was not confirmed. Review and revoke your old session after signing in.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  void dispose(){
    _auth?.clear();_auth?.transport.close();
    _email.dispose();_password.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    if(_api!=null)return ConnectedSessionGate(key:ObjectKey(_api),api:_api!,onSignOut:()=>_signOut());
    return GradientBackground(child:Scaffold(
      body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:480),
        child:ListView(padding:const EdgeInsets.all(24),children:[
          const SurePesaLogo(size:30),
          const SizedBox(height:32),
          Text('Welcome back',style:Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height:10),
          const Text('Sign in with your approved SUREPESA test identity. Business and Wakala use separate authorized workspaces.'),
          const SizedBox(height:12),
          const Text('CONNECTED SANDBOX · No real money or provider credentials',style:TextStyle(color:SpColors.warning,fontSize:12,fontWeight:FontWeight.w700)),
          const SizedBox(height:24),
          if(_auth!=null)AutofillGroup(child:Form(key:_form,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            TextFormField(controller:_email,enabled:!_busy,keyboardType:TextInputType.emailAddress,
              autofillHints:const [AutofillHints.username],decoration:const InputDecoration(labelText:'Approved test email'),
              validator:(v)=>v==null||!v.contains('@')?'Enter your test email':null),
            const SizedBox(height:12),
            TextFormField(controller:_password,enabled:!_busy,obscureText:_obscure,autofillHints:const [AutofillHints.password],
              decoration:InputDecoration(labelText:'Test identity password',suffixIcon:IconButton(onPressed:()=>setState(()=>_obscure=!_obscure),icon:Icon(_obscure?Icons.visibility_outlined:Icons.visibility_off_outlined))),
              validator:(v)=>v==null||v.isEmpty?'Enter your test identity password':null),
            const SizedBox(height:20),
            FilledButton(onPressed:_busy?null:_signIn,child:const Text('Sign in')),
          ]))),
          if(_busy)...[const SizedBox(height:16),const LinearProgressIndicator()],
          if(_message!=null)...[const SizedBox(height:16),Text(_message!,style:const TextStyle(color:SpColors.warning))],
        ]),
      ))),
    ));
  }
}
