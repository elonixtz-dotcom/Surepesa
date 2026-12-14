import test from 'node:test';
import assert from 'node:assert/strict';
import {signLink,verifyLink,parseMinor,sandboxSubject,parseCashCountMinor} from '../src/security.mjs';
import {elonixSandbox,validateElonixSandbox} from '../src/elonix-sandbox.mjs';
import {createNeonProvider,sessionIdentity,readBrowserCookie,browserCookie,upstreamCookie} from '../src/neon-session.mjs';
const key='synthetic-test-key-32-bytes-or-longer';
const id='f596d700-5430-42a4-8e21-94de3ebd7245';
test('signed link verifies and is deterministic for idempotent retries',()=>{
  const token=signLink(id,key);assert.equal(verifyLink(token,key),id);assert.equal(signLink(id,key),token);
});
test('tampered or wrong-key links fail',()=>{
  const token=signLink(id,key);
  assert.equal(verifyLink('a'+token.slice(1),key),null);
  assert.equal(verifyLink(token,key+'x'),null);
  assert.equal(verifyLink(token+'.extra',key),null);
  assert.throws(()=>signLink(id,'short'));
});
test('integer minor units and range',()=>{
  assert.equal(parseMinor('15000000'),'15000000');
  for(const v of [15000000,'9999','1000000001','10.00','-10000','1e5',null])assert.throws(()=>parseMinor(v));
});
test('only allowlisted verified and non-banned subjects',()=>{
  const allow=new Set(['test-a']);
  assert.equal(sandboxSubject({sub:'test-a',emailVerified:true},allow),'test-a');
  for(const claims of [{sub:'test-b',emailVerified:true},{sub:'test-a',emailVerified:false},{sub:'test-a',emailVerified:true,banned:true}])assert.throws(()=>sandboxSubject(claims,allow));
});

test('cash count minor units accept zero and digits, reject invalid or oversized values',()=>{
  for(const [input,output] of [['0','0'],['115000000','115000000'],['100000000000','100000000000']])
    assert.equal(parseCashCountMinor(input),output);
  for(const v of [0,'-1','10.5','1e3','100000000001','\\d','',null])
    assert.throws(()=>parseCashCountMinor(v));
});

test('Elonix-only configuration accepts approved endpoint and refuses cross-project connections',()=>{
  const db='postgresql://sample:fixture@'+elonixSandbox.dbHost+'/'+elonixSandbox.database+'?sslmode=verify-full';
  const auth=elonixSandbox.authBase,jwks=elonixSandbox.jwks;
  assert.equal(validateElonixSandbox(db,auth,jwks).dbUrl.hostname,elonixSandbox.dbHost);
  assert.equal(validateElonixSandbox(db+'&channel_binding=require',auth,jwks).jwksUrl.href,jwks);
  for(const invalid of [
    db.replace(elonixSandbox.dbHost,'another-project.example.test'),
    db.replace('/operations_mobile_sandbox','/neondb'),
    db.replace('verify-full','require'),
    db+'&host=another-project.example.test',
    db+'&sslmode=disable',
    db+'&options=-c%20search_path%3Dpublic',
  ])assert.throws(()=>validateElonixSandbox(invalid,auth,jwks));
  assert.throws(()=>validateElonixSandbox(db,'https://another-auth.example.test',jwks));
  assert.throws(()=>validateElonixSandbox(db,auth,'https://another-auth.example.test/jwks'));
  assert.throws(()=>validateElonixSandbox(db,auth+'/different-project',jwks));
  assert.throws(()=>validateElonixSandbox(db,auth,jwks+'?redirect=elsewhere'));
});

const now=1800000000000,allowed=new Set(['test-a']);
const claims={sub:'test-a',emailVerified:true,iat:Math.floor(now/1000)};
const live={user:{id:'test-a',emailVerified:true},session:{id:'provider-session-123',userId:'test-a',
  createdAt:new Date(now-60000).toISOString(),expiresAt:new Date(now+3600000).toISOString(),
  updatedAt:new Date(now).toISOString(),token:'never-expose-this-fixture'}};
test('provider session id and original creation time, not JWT refresh, identify a device',()=>{
  const result=sessionIdentity(live,claims,allowed,now);
  const refreshed=sessionIdentity({...live,session:{...live.session,updatedAt:new Date(now+10000).toISOString()}},
    {...claims,iat:claims.iat+10},allowed,now+10000);
  assert.deepEqual(result,refreshed);
  assert.equal(result.authAt,live.session.createdAt);
  assert.notEqual(result.hash,live.session.id);
  assert.throws(()=>sessionIdentity({...live,user:{...live.user,id:'other'}},claims,allowed,now));
  assert.throws(()=>sessionIdentity({...live,session:{...live.session,userId:'other'}},claims,allowed,now));
  assert.throws(()=>sessionIdentity({...live,user:{...live.user,emailVerified:false}},claims,allowed,now));
  assert.throws(()=>sessionIdentity({...live,session:{...live.session,expiresAt:new Date(now-1).toISOString()}},claims,allowed,now));
  assert.throws(()=>sessionIdentity({...live,session:{...live.session,createdAt:'invalid'}},claims,allowed,now));
});
test('dedicated HttpOnly cookie does not accept duplicate or unrelated session values',()=>{
  const cookie=browserCookie('synthetic.signed%3D');
  assert.match(cookie,/HttpOnly; Secure; SameSite=Strict/);
  assert.equal(readBrowserCookie(cookie),'synthetic.signed%3D');
  assert.throws(()=>readBrowserCookie('__Host-surepesa-ops-session=a; __Host-surepesa-ops-session=b'));
  assert.throws(()=>readBrowserCookie('__Secure-neon-auth.session_token=other'));
  assert.throws(()=>browserCookie('bad\r\nheader'));
  const headers=new Headers();
  headers.append('set-cookie','__Secure-neon-auth.session_token=synthetic; Path=/; HttpOnly; Secure');
  headers.append('set-cookie','__Secure-neon-auth.session_data=cache; Path=/; HttpOnly; Secure');
  assert.equal(upstreamCookie(headers),'synthetic');
});
test('provider lookup uses pinned endpoint, ignores cookie cache and fails closed',async()=>{
  const seen=[];
  const dynamicLive={...live,session:{...live.session,createdAt:new Date(Date.now()-60000).toISOString(),
    expiresAt:new Date(Date.now()+3600000).toISOString()}};
  let revoked=false;
  const p=createNeonProvider({origin:'https://sample.example.test',allowed,verifyJwt:async()=>claims,
    fetchImpl:async(url,init)=>{
      seen.push({url,init});
      assert.equal(init.headers.cookie,'__Secure-neon-auth.session_token=synthetic');
      assert.equal(init.redirect,'error');
      return Response.json(revoked?null:dynamicLive);
    }});
  const identity=await p.verify('synthetic','verified-jwt-fixture');
  assert.equal(identity.owner,'test-a');
  assert.equal(seen[0].url,elonixSandbox.authBase+'/get-session?disableCookieCache=true&disableRefresh=true');
  revoked=true;
  await assert.rejects(p.verify('synthetic','verified-jwt-fixture'));
});
test('sign-in validates upstream test identity and emits only its verified JWT and cookie',async()=>{
  const dynamicLive={...live,session:{...live.session,createdAt:new Date(Date.now()-60000).toISOString(),
    expiresAt:new Date(Date.now()+3600000).toISOString()}};
  const seen=[];
  const p=createNeonProvider({origin:'https://sample.example.test',allowed,verifyJwt:async()=>claims,
    fetchImpl:async(url,init)=>{
      seen.push(url);
      if(url.endsWith('/sign-in/email')){
        assert.equal(init.headers.origin,'https://sample.example.test');
        return Response.json({token:'private-upstream-fixture'},{headers:{'set-cookie':'__Secure-neon-auth.session_token=synthetic; Path=/; Secure; HttpOnly'}});
      }
      if(url.includes('/get-session?'))return Response.json(dynamicLive);
      if(url.endsWith('/token'))return Response.json({token:'verified-jwt-fixture'});
      throw Error('Unexpected request');
    }});
  const result=await p.signIn('fixture@example.test','sample-password');
  assert.deepEqual(result,{cookie:'synthetic',jwt:'verified-jwt-fixture'});
  assert.equal(seen.length,3);
});
