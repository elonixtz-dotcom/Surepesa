import test from 'node:test';
import assert from 'node:assert/strict';
import {signLink,verifyLink,parseMinor,sandboxSubject,parseCashCountMinor,sandboxSessionIdentity} from '../src/security.mjs';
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
