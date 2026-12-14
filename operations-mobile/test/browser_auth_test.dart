import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:surepesa/operations/browser_auth.dart';

String fixtureToken(){
  final payload=base64Url.encode(utf8.encode(jsonEncode({'exp':DateTime.now().add(const Duration(minutes:10)).millisecondsSinceEpoch~/1000}))).replaceAll('=','');
  return 'fixture.$payload.signature';
}
void main(){
  test('browser sign-in and token refresh stay at configured origin; local signout clears JWT',()async{
    final paths=<String>[];
    final token=fixtureToken();
    final auth=SandboxBrowserAuth(origin:Uri.parse('https://sample.example.test'),transport:MockClient((r)async{
      paths.add(r.url.path);
      expect(r.url.origin,'https://sample.example.test');
      if(r.url.path=='/auth/sign-in/email')expect(jsonDecode(r.body),{'email':'test@example.test','password':'fixture'});
      if(r.url.path=='/auth/sign-out')return http.Response('{"sandbox":true,"status":"signed-out"}',200);
      return http.Response(jsonEncode({'sandbox':true,'token':token}),200);
    }));
    await auth.signIn('test@example.test','fixture');
    expect(await auth.token(),token);
    expect(paths,['/auth/sign-in/email']);
    await auth.signOut();
    await auth.token();
    expect(paths,['/auth/sign-in/email','/auth/sign-out','/auth/token']);
  });
  test('non-sandbox identity response does not activate connected session',()async{
    final auth=SandboxBrowserAuth(origin:Uri.parse('https://sample.example.test'),transport:MockClient((_)async=>
      http.Response(jsonEncode({'token':fixtureToken()}),200)));
    await expectLater(auth.token(),throwsFormatException);
  });
}
