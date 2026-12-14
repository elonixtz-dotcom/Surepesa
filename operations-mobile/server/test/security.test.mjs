import test from 'node:test';
import assert from 'node:assert/strict';
import {signLink,verifyLink,parseMinor,sandboxSubject,parseCashCountMinor,sandboxSessionIdentity} from '../src/security.mjs';
import {elonixSandbox,validateElonixSandbox} from '../src/elonix-sandbox.mjs';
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

test('verified issuer sid and actual auth time are required and refresh keeps session hash',()=>{
  const now=1800000000,allow=new Set(['test-a']);
  const claims={sub:'test-a',emailVerified:true,sid:'issuer-session-A',auth_time:now-600,iat:now-20};
  const identity=sandboxSessionIdentity(claims,allow,now);
  const refreshed=sandboxSessionIdentity({...claims,iat:now},allow,now);
  assert.equal(identity.hash,refreshed.hash);
  assert.equal(identity.authAt,refreshed.authAt);
  assert.equal(identity.owner,'test-a');
  assert.notEqual(identity.hash,claims.sid);
  assert.notEqual(identity.hash,sandboxSessionIdentity({...claims,sid:'issuer-session-B'},allow,now).hash);
  for(const patch of [{sid:null},{sid:'bad sid'},{auth_time:null},{auth_time:now+31},{iat:now+31},{iat:now-700},{sub:'other'},{emailVerified:false}]){
    assert.throws(()=>sandboxSessionIdentity({...claims,...patch},allow,now));
  }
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
