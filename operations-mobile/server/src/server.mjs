import http from 'node:http';
import {createHash} from 'node:crypto';
import {createRemoteJWKSet,jwtVerify} from 'jose';
import pg from 'pg';
import {methods,providers,uuidPattern,signLink,verifyLink,parseMinor,parseCashCountMinor} from './security.mjs';

import {validateElonixSandbox} from './elonix-sandbox.mjs';
import {createNeonProvider,ProviderAuthError,readBrowserCookie,browserCookie,clearBrowserCookie} from './neon-session.mjs';
import {createSandboxProviderAdapter,SampleProviderError} from './provider-adapter.mjs';

const required=(key)=>{const value=process.env[key];if(!value)throw new Error('Missing '+key);return value;};
if(required('OPS_MODE')!=='sandbox')throw new Error('Sandbox only');
const providerAdapter=createSandboxProviderAdapter('sandbox');
const agencyBank=provider=>['NBC','CRDB','NMB'].includes(provider);
const bankRegistration=r=>({sandbox:true,id:r.id,provider:r.provider,state:r.state,sampleRef:r.sample_ref,
  accountId:r.account_id,activationExpiresAt:r.activation_expires_at,activatedAt:r.activated_at,revokedAt:r.revoked_at,
  actualBankAuthorization:false,hardwareAttested:false});
const {dbUrl,issuer,jwksUrl}=validateElonixSandbox(
  required('OPS_DATABASE_URL'),required('OPS_AUTH_ISSUER'),required('OPS_AUTH_JWKS_URL'));
const audience=required('OPS_AUTH_AUDIENCE');
const jwks=createRemoteJWKSet(jwksUrl);
const allowed=new Set(required('OPS_TEST_SUBJECTS').split(',').map(s=>s.trim()).filter(Boolean));
const secret=required('OPS_LINK_SECRET');
if(Buffer.byteLength(secret)<32||!allowed.size)throw new Error('Strong secret and approved test subjects required');
const origin=new URL(required('OPS_PUBLIC_ORIGIN'));
if(origin.protocol!=='https:'||origin.username||origin.password||origin.pathname!=='/'||origin.search||origin.hash)throw new Error('Use a dedicated HTTPS sandbox origin');
// Browser login is explicit opt-in. Deploy only behind the dedicated
// HTTPS same-origin gateway with external login abuse controls.
const browserAuthEnabled=process.env.OPS_BROWSER_AUTH_ENABLED==='true';
const verifyJwt=async token=>(await jwtVerify(token,jwks,{issuer,audience,algorithms:['EdDSA'],
  requiredClaims:['sub','exp','iat'],maxTokenAge:'15m',clockTolerance:30})).payload;
const neonProvider=createNeonProvider({origin:origin.origin,allowed,verifyJwt});
const pool=new pg.Pool({connectionString:dbUrl.toString(),max:3,connectionTimeoutMillis:5000,statement_timeout:5000});
const check=await pool.query("SELECT current_database() AS db, to_regclass('ops.payment_requests') AS schema, to_regclass('ops.collection_outcomes') AS outcomes, to_regclass('ops.agency_operations') AS agency, to_regclass('ops.device_sessions') AS devices, to_regclass('ops.recovery_receipts') AS recovery, to_regclass('ops.provider_connection_attempts') AS provider_connections, to_regclass('ops.bank_device_registrations') AS bank_devices");
if(check.rows[0]?.db!=='operations_mobile_sandbox'||!check.rows[0]?.schema||!check.rows[0]?.outcomes||!check.rows[0]?.agency||!check.rows[0]?.devices||!check.rows[0]?.recovery||!check.rows[0]?.provider_connections||!check.rows[0]?.bank_devices)throw new Error('Sandbox migration not found');
class ApiError extends Error {constructor(status,message){super(message);this.status=status;}}
const bad=(message)=>new ApiError(400,message);
const notFound=()=>new ApiError(404,'Not found');
const text=(value,min,max)=>{if(typeof value!=='string'||value.trim().length<min||value.trim().length>max)throw bad('Invalid text field');return value.trim();};
const uuid=(value)=>{if(!uuidPattern.test(value))throw notFound();return value;};
const respond=(res,status,body)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Robots-Tag':'noindex, nofollow'});res.end(JSON.stringify(body));};
const query=async(sql,params=[])=>(await pool.query(sql,params)).rows;
async function body(req){
  if(!String(req.headers['content-type']||'').toLowerCase().startsWith('application/json'))throw new ApiError(415,'JSON required');
  let size=0;const chunks=[];
  for await(const chunk of req){size+=chunk.length;if(size>8192)throw new ApiError(413,'Body too large');chunks.push(chunk);}
  try{const parsed=JSON.parse(Buffer.concat(chunks).toString('utf8'));if(!parsed||Array.isArray(parsed)||typeof parsed!=='object')throw Error();return parsed;}catch{throw bad('Invalid JSON');}
}
async function verifiedIdentity(req){
  const h=req.headers.authorization;
  if(!h||!/^Bearer [^ ]+$/.test(h)||h.length>12000)throw new ApiError(401,'Sign in required');
  const cookie=readBrowserCookie(req.headers.cookie);
  return neonProvider.verify(cookie,h.slice(7));
}
async function activeSession(identity){
  const [s]=await query('SELECT * FROM ops.active_device_session($1,$2,$3)',[identity.owner,identity.hash,identity.authAt]);
  return s;
}
const deviceRecord=(r,currentId)=>({id:r.id,platform:r.platform,current:r.id===currentId,
  enrolledAt:r.enrolled_at,expiresAt:r.expires_at,revokedAt:r.revoked_at,
  state:r.revoked_at?'REVOKED':r.expires_at<=new Date()?'EXPIRED':'ACTIVE'});
const recoveryRecord=r=>({id:r.id,workspaceId:r.workspace_id,requestKey:r.request_key,action:r.action_name,
  recordId:r.record_id,state:r.record_state,amountMinor:r.amount_minor,committedAt:r.committed_at,acknowledged:r.acknowledged_at!==null});
// Same owner lock as device revocation. The existing scoped SQL financial
// functions and the receipt execute on ONE connection in ONE transaction.
async function ownerTransaction(identity,run){
  const client=await pool.connect();
  try{
    await client.query('BEGIN');
    const q=async(sql,params=[])=>(await client.query(sql,params)).rows;
    await q('SELECT pg_advisory_xact_lock(hashtextextended($1,0))',[identity.owner]);
    await q('SELECT * FROM ops.active_device_session($1,$2,$3)',[identity.owner,identity.hash,identity.authAt]);
    const result=await run(q);
    await client.query('COMMIT');
    return result;
  }catch(e){
    try{await client.query('ROLLBACK');}catch{}
    throw e;
  }finally{client.release();}
}
function recoveryKey(req){
  const key=req.headers['idempotency-key'];
  if(typeof key!=='string'||!/^[A-Za-z0-9_-]{16,128}$/.test(key))throw bad('Original sample request key required');
  return key;
}
async function financialWrite(res,identity,w,key,action,args,status,perform){
  const fingerprint=createHash('sha256').update(JSON.stringify(args)).digest('hex');
  const result=await ownerTransaction(identity,async q=>{
    const [existing]=await q('SELECT * FROM ops.lookup_recovery($1,$2,$3,$4,$5)',[identity.owner,w.id,key,fingerprint,action]);
    if(existing)return {sandbox:true,replayed:true,recovery:recoveryRecord(existing)};
    const body=await perform(q);
    const recordId=uuid(body.id??body.requestId);
    const recordState=body.financialOutcome==='SIMULATED_SETTLED'||body.financialOutcome==='SIMULATED_REFUNDED'
      ?body.financialOutcome:body.state??'COUNT_RECORDED';
    const amount=body.amountMinor??body.countedMinor??null;
    const [receipt]=await q('SELECT * FROM ops.record_recovery($1,$2,$3,$4,$5,$6,$7,$8)',
      [identity.owner,w.id,key,fingerprint,action,recordId,recordState,amount]);
    return {...body,sandbox:true,recovery:recoveryRecord(receipt)};
  });
  return respond(res,result.replayed?200:status,result);
}
async function workspace(owner,id){
  const [w]=await query('SELECT id,kind,display_name FROM ops.workspaces WHERE id=$1 AND owner_sub=$2',[uuid(id),owner]);
  if(!w)throw notFound();
  return w;
}
const state=(r)=>r.expires_at<=new Date()&&['CREATED','AWAITING_PROVIDER'].includes(r.state)?'EXPIRED':r.state;
const record=(r)=>({id:r.id,kind:r.kind,amountMinor:r.amount_minor,currency:r.currency,description:r.description,state:state(r),payerMethod:r.payer_method,expiresAt:r.expires_at,sandbox:true});
const share=(r)=>({...record(r),financialOutcome:r.financial_outcome??(r.state==='SIMULATED_CONFIRMED'?'AWAITING_SETTLEMENT':null),checkoutUrl:origin.origin+'/checkout/'+signLink(r.id,secret)});
const agencyRecord=r=>({id:r.id,accountId:r.account_id,service:r.service,amountMinor:r.amount_minor,reference:r.sample_reference,state:r.state,createdAt:r.created_at,currency:'TZS',sandbox:true});
const connectionRecord=r=>({id:r.id,provider:r.provider,sampleRef:r.sample_ref,requestKey:r.request_key,state:r.state,accountId:r.account_id,createdAt:r.created_at,sandbox:true});
const agencyCount=c=>({id:c.id,countedMinor:c.counted_minor,expectedMinor:c.expected_minor,differenceMinor:(BigInt(c.counted_minor)-BigInt(c.expected_minor)).toString(),createdAt:c.created_at,sandbox:true});
async function route(req,res){
  const url=new URL(req.url,'http://localhost');const p=url.pathname.split('/').filter(Boolean), method=req.method;
  if(url.pathname==='/health'&&method==='GET')return respond(res,200,{sandbox:true,status:'ready'});
  if(p[0]==='auth'){
    if(!browserAuthEnabled)throw notFound();
    if(req.headers['sec-fetch-site']&&req.headers['sec-fetch-site']!=='same-origin')
      throw new ApiError(403,'Same-origin sandbox access required');
    if(method==='POST'&&req.headers.origin!==origin.origin)
      throw new ApiError(403,'Same-origin sandbox access required');
    if(p.length===3&&p[1]==='sign-in'&&p[2]==='email'&&method==='POST'){
      const b=await body(req);
      const email=text(b.email,3,254);
      if(typeof b.password!=='string'||b.password.length<1||b.password.length>1024)throw bad('Invalid sign-in');
      const result=await neonProvider.signIn(email,b.password);
      res.setHeader('Set-Cookie',browserCookie(result.cookie));
      return respond(res,200,{sandbox:true,token:result.jwt});
    }
    if(p.length===2&&p[1]==='token'&&method==='GET'){
      const token=await neonProvider.token(readBrowserCookie(req.headers.cookie));
      return respond(res,200,{sandbox:true,token});
    }
    if(p.length===2&&p[1]==='sign-out'&&method==='POST'){
      await body(req);
      res.setHeader('Set-Cookie',clearBrowserCookie);
      if(!req.headers.cookie)return respond(res,200,{sandbox:true,status:'local-session-cleared'});
      const cookie=readBrowserCookie(req.headers.cookie);
      await neonProvider.signOut(cookie);
      return respond(res,200,{sandbox:true,status:'signed-out'});
    }
    throw notFound();
  }
  if(p[0]==='checkout'&&p.length===2){
    const id=verifyLink(p[1],secret);if(!id)throw notFound();
    if(method==='GET'){
      const [r]=await query('SELECT pr.*,w.display_name FROM ops.payment_requests pr JOIN ops.workspaces w ON w.id=pr.workspace_id WHERE pr.id=$1 AND pr.kind IN (\'COLLECTION\',\'QR\')',[id]);
      if(!r)throw notFound();
      return respond(res,200,{...record(r),merchant:r.display_name,methods,notice:'SANDBOX ONLY - no money moves.'});
    }
    if(method==='POST'){
      const b=await body(req);
      if(!methods.includes(b.method))throw bad('Unsupported sample payment method');
      const [r]=await query('SELECT * FROM ops.choose_method($1,$2)',[id,b.method]);
      return respond(res,200,record(r));
    }
    throw notFound();
  }
  if(p[0]!=='v1'||!['workspaces','session','sessions','recovery'].includes(p[1]))throw notFound();
  const identity=await verifiedIdentity(req);
  const owner=identity.owner;
  if(p[1]==='session'&&p.length===3&&p[2]==='enroll'&&method==='POST'){
    const b=await body(req);
    if(!['WEB','ANDROID','IOS','OTHER'].includes(b.platform))throw bad('Unsupported sample platform');
    const [s]=await query('SELECT * FROM ops.enroll_device_session($1,$2,$3,$4)',[owner,identity.hash,b.platform,identity.authAt]);
    return respond(res,201,{session:deviceRecord(s,s.id),sandbox:true});
  }
  const current=await activeSession(identity);
  if(p[1]==='session'&&p.length===2&&method==='GET')
    return respond(res,200,{session:deviceRecord(current,current.id),sandbox:true});
  if(p[1]==='sessions'){
    if(p.length===2&&method==='GET'){
      const rows=await query('SELECT * FROM ops.device_sessions WHERE owner_sub=$1 ORDER BY (id=$2) DESC,enrolled_at DESC LIMIT 100',[owner,current.id]);
      return respond(res,200,{sessions:rows.map(r=>deviceRecord(r,current.id)),sandbox:true});
    }
    if(p.length===4&&p[3]==='revoke'&&method==='POST'){
      const b=await body(req);
      if(b.confirmed!==true)throw bad('Explicit session revocation required');
      const [s]=await query('SELECT * FROM ops.revoke_device_session($1,$2,$3,$4)',[owner,identity.hash,identity.authAt,uuid(p[2])]);
      return respond(res,200,{session:deviceRecord(s,current.id),sandbox:true});
    }
  }
  if(p[1]==='recovery'){
    if(p.length===2&&method==='GET'){
      const receipt=await ownerTransaction(identity,async q=>{
        const [r]=await q('SELECT * FROM ops.recovery_receipts WHERE owner_sub=$1 AND acknowledged_at IS NULL',[owner]);
        return r?recoveryRecord(r):null;
      });
      return respond(res,200,{receipt,sandbox:true});
    }
    if(p.length===4&&p[3]==='acknowledge'&&method==='POST'){
      const b=await body(req);
      if(b.confirmed!==true)throw bad('Explicit receipt review required');
      const id=uuid(p[2]);
      const receipt=await ownerTransaction(identity,async q=>{
        const [r]=await q('SELECT * FROM ops.acknowledge_recovery($1,$2)',[owner,id]);
        return recoveryRecord(r);
      });
      return respond(res,200,{receipt,sandbox:true});
    }
    throw notFound();
  }
  if(p[1]!=='workspaces')throw notFound();
  if(p.length===2&&method==='GET')return respond(res,200,{workspaces:await query('SELECT id,kind,display_name,created_at FROM ops.workspaces WHERE owner_sub=$1 ORDER BY created_at',[owner]),sandbox:true});
  if(p.length===2&&method==='POST'){
    const b=await body(req);
    if(!['BUSINESS','WAKALA'].includes(b.kind))throw bad('Invalid workspace kind');
    const name=text(b.displayName,2,80);
    const [w]=await query('INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES($1,$2,$3) ON CONFLICT(owner_sub,kind) DO UPDATE SET owner_sub=EXCLUDED.owner_sub RETURNING id,kind,display_name',[owner,b.kind,name]);
    return respond(res,201,{workspace:w,sandbox:true});
  }
  if(p.length<4)throw notFound();
  const w=await workspace(owner,p[2]);
  if(p[3]==='provider-catalog'&&p.length===4&&method==='GET'){
    return respond(res,200,{providers:providerAdapter.catalog(w.kind),sandbox:true});
  }
  if(p[3]==='bank-devices'&&w.kind==='WAKALA'){
    if(p.length===4&&method==='GET'){
      const rows=await ownerTransaction(identity,q=>q(
        'SELECT * FROM ops.bank_device_registrations WHERE workspace_id=$1 AND device_session_id=$2 ORDER BY created_at DESC LIMIT 100',[w.id,current.id]));
      return respond(res,200,{sandbox:true,registrations:rows.map(bankRegistration)});
    }
    if(p.length===4&&method==='POST'){
      const b=await body(req),key=recoveryKey(req);
      const decision=providerAdapter.authorizeSample(w.kind,b);
      if(!agencyBank(decision.provider))throw bad('Select a sample bank agency');
      const [r]=await ownerTransaction(identity,q=>q(
        'SELECT * FROM ops.request_sample_bank_device($1,$2,$3,$4,$5,$6,$7)',
        [owner,w.id,current.id,decision.provider,decision.sampleRef,decision.state,key]));
      return respond(res,200,{sandbox:true,registration:bankRegistration(r)});
    }
    if(p.length===6&&method==='POST'&&['activate','revoke'].includes(p[5])){
      const b=await body(req);
      if(b.confirmed!==true||Object.keys(b).length!==1)throw bad('Explicit sample registration confirmation required');
      const fn=p[5]==='activate'?'activate_sample_bank_device':'revoke_sample_bank_device';
      const [r]=await ownerTransaction(identity,q=>q(
        'SELECT * FROM ops.'+fn+'($1,$2,$3,$4)',[owner,w.id,current.id,uuid(p[4])]));
      return respond(res,200,{sandbox:true,registration:bankRegistration(r)});
    }
    throw notFound();
  }
  if(p[3]==='provider-connections'){
    if(p.length===4&&method==='GET'){
      const rows=await ownerTransaction(identity,q=>q(
        'SELECT * FROM ops.provider_connection_attempts WHERE workspace_id=$1 ORDER BY created_at DESC,id DESC LIMIT 100',[w.id]));
      return respond(res,200,{attempts:rows.map(connectionRecord),sandbox:true});
    }
    if(p.length===4&&method==='POST'){
      const b=await body(req),key=recoveryKey(req);
      const decision=providerAdapter.authorizeSample(w.kind,b);
      if(w.kind==='WAKALA'&&agencyBank(decision.provider))throw bad('Use the bank device registration flow');
      const [r]=await ownerTransaction(identity,q=>q(
        'SELECT * FROM ops.record_sample_provider_attempt($1,$2,$3,$4,$5,$6)',
        [owner,w.id,decision.provider,decision.sampleRef,decision.state,key]));
      return respond(res,200,{connection:connectionRecord(r),sandbox:true});
    }
    if(p.length===5&&method==='GET'){
      const id=uuid(p[4]);
      const [r]=await ownerTransaction(identity,q=>q(
        "SELECT a.id,a.provider,a.sample_ref,a.state,COALESCE(f.float_minor,0)::text AS float_minor,pc.verified_at FROM ops.accounts a JOIN LATERAL (SELECT created_at AS verified_at FROM ops.provider_connection_attempts WHERE workspace_id=a.workspace_id AND account_id=a.id AND state='SAMPLE_VERIFIED' ORDER BY created_at DESC LIMIT 1) pc ON true LEFT JOIN ops.agency_float f ON f.workspace_id=a.workspace_id AND f.account_id=a.id WHERE a.workspace_id=$1 AND a.id=$2 AND a.state='SAMPLE_ACTIVE'",
        [w.id,id]));
      if(!r)throw notFound();
      return respond(res,200,providerAdapter.profile(w.kind,r,new Date().toISOString()));
    }
    throw notFound();
  }
  if(p[3]==='transaction-status'&&p.length===5&&method==='GET'){
    const id=uuid(p[4]);
    const [r]=await ownerTransaction(identity,q=>q(w.kind==='WAKALA'
      ?'SELECT o.*,a.provider FROM ops.agency_operations o JOIN ops.accounts a ON a.workspace_id=o.workspace_id AND a.id=o.account_id WHERE o.workspace_id=$1 AND o.id=$2'
      :"SELECT pr.*,a.provider,o.outcome AS financial_outcome FROM ops.payment_requests pr JOIN ops.accounts a ON a.workspace_id=pr.workspace_id AND a.id=pr.account_id LEFT JOIN ops.collection_outcomes o ON o.workspace_id=pr.workspace_id AND o.request_id=pr.id WHERE pr.workspace_id=$1 AND pr.id=$2 AND pr.kind IN ('COLLECTION','QR')",
      [w.id,id]));
    if(!r)throw notFound();
    return respond(res,200,providerAdapter.transactionStatus(w.kind,r,new Date()));
  }
  if(p[3]==='reconciliation'&&p.length===5&&method==='GET'){
    const key=p[4];
    if(!/^[A-Za-z0-9_-]{16,128}$/.test(key))throw bad('Invalid original request key');
    const [r]=await ownerTransaction(identity,q=>q(
      'SELECT * FROM ops.recovery_receipts WHERE owner_sub=$1 AND workspace_id=$2 AND request_key=$3',[owner,w.id,key]));
    return respond(res,200,{sandbox:true,source:'SUREPESA_SANDBOX',
      receipt:r?recoveryRecord(r):null,status:r?'RECORDED_SAMPLE_INSTRUCTION':'NO_RECEIPT_FOUND',
      externalProviderStatus:'NOT_CONNECTED',notice:'No receipt is not proof of a failed external transaction.'});
  }
  if(p[3]==='accounts'&&p.length===4){
    if(method==='GET')return respond(res,200,{accounts:await query('SELECT id,provider,sample_ref,state FROM ops.accounts WHERE workspace_id=$1 ORDER BY created_at',[w.id]),sandbox:true});
    if(method==='POST'){
      const b=await body(req);
      if(!providers.includes(b.provider)||(w.kind==='WAKALA'&&b.provider==='Selcom')||typeof b.sampleRef!=='string'||!/^SAMPLE-[A-Za-z0-9-]{1,30}$/.test(b.sampleRef))throw bad('Select a synthetic sample account');
      if(w.kind==='WAKALA'&&agencyBank(b.provider))throw bad('Use the bank device registration flow');
      const [a]=await query('INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES($1,$2,$3) ON CONFLICT(workspace_id,provider,sample_ref) DO UPDATE SET sample_ref=EXCLUDED.sample_ref RETURNING id,provider,sample_ref,state',[w.id,b.provider,b.sampleRef]);
      return respond(res,201,{account:a,sandbox:true});
    }
  }
  if(p[3]==='agency'&&w.kind==='WAKALA'){
    if(p.length===5&&p[4]==='position'&&method==='GET'){
      const [pos]=await query('SELECT cash_minor,reserve_minor FROM ops.agency_positions WHERE workspace_id=$1',[w.id]);
      const accounts=await query(`SELECT a.id,a.provider,a.sample_ref,a.state,COALESCE(f.float_minor,0)::text AS "floatMinor" FROM ops.accounts a LEFT JOIN ops.agency_float f ON f.account_id=a.id AND f.workspace_id=a.workspace_id WHERE a.workspace_id=$1 ORDER BY a.created_at`,[w.id]);
      const [count]=await query('SELECT * FROM ops.agency_cash_counts WHERE workspace_id=$1 ORDER BY created_at DESC LIMIT 1',[w.id]);
      return respond(res,200,{cashMinor:pos?.cash_minor??'120000000',reserveMinor:pos?.reserve_minor??'100000000',accounts,lastCashCount:count?agencyCount(count):null,currency:'TZS',sandbox:true,notice:'Synthetic opening cash and finite reserve; no actual funds.'});
    }
    if(p.length===5&&p[4]==='operations'&&method==='GET'){
      const rows=await query('SELECT * FROM ops.agency_operations WHERE workspace_id=$1 ORDER BY created_at DESC LIMIT 100',[w.id]);
      return respond(res,200,{operations:rows.map(agencyRecord),sandbox:true});
    }
    if(p.length===5&&p[4]==='operations'&&method==='POST'){
      const b=await body(req),key=recoveryKey(req);
      if(!['CASH_IN','CASH_OUT','SEND','ELECTRICITY','SCHOOL','BILL','AIRTIME','REFILL'].includes(b.service)||typeof b.reference!=='string'||!/^SAMPLE-[A-Za-z0-9-]{1,40}$/.test(b.reference))throw bad('Use a supported service and synthetic reference');
      let amount;try{amount=parseMinor(b.amountMinor);}catch{throw bad('Invalid amount in TZS minor units');}
      const accountId=uuid(b.accountId);
      return financialWrite(res,identity,w,key,'AGENCY_CREATE',[accountId,b.service,amount,b.reference],201,async q=>{
        await q('SELECT ops.require_bank_agency_session($1,$2,$3,$4,$5)',[owner,w.id,current.id,accountId,b.service]);
        const [r]=await q('SELECT * FROM ops.open_agency_operation($1,$2,$3,$4,$5,$6,$7)',[owner,w.id,accountId,b.service,amount,b.reference,key]);
        return agencyRecord(r);
      });
    }
    if(p.length===7&&p[4]==='operations'&&method==='POST'&&p[6]==='simulate'){
      const b=await body(req);if(typeof b.success!=='boolean')throw bad('Explicit sample outcome required');
      const id=uuid(p[5]);
      return financialWrite(res,identity,w,recoveryKey(req),'AGENCY_SIMULATE',[id,b.success],200,async q=>{
        const [operation]=await q('SELECT account_id,service FROM ops.agency_operations WHERE workspace_id=$1 AND id=$2',[w.id,id]);
        if(!operation)throw notFound();
        await q('SELECT ops.require_bank_agency_session($1,$2,$3,$4,$5)',[owner,w.id,current.id,operation.account_id,operation.service]);
        const [r]=await q('SELECT * FROM ops.resolve_agency_operation($1,$2,$3,$4)',[owner,w.id,id,b.success]);
        return agencyRecord(r);
      });
    }
    if(p.length===7&&p[4]==='operations'&&method==='POST'&&p[6]==='handover'){
      const b=await body(req);if(b.confirmed!==true)throw bad('Explicit sample handover required');
      const id=uuid(p[5]);
      return financialWrite(res,identity,w,recoveryKey(req),'AGENCY_HANDOVER',[id,true],200,async q=>{
        const [operation]=await q('SELECT account_id,service FROM ops.agency_operations WHERE workspace_id=$1 AND id=$2',[w.id,id]);
        if(!operation)throw notFound();
        await q('SELECT ops.require_bank_agency_session($1,$2,$3,$4,$5)',[owner,w.id,current.id,operation.account_id,operation.service]);
        const [r]=await q('SELECT * FROM ops.record_agency_handover($1,$2,$3)',[owner,w.id,id]);
        return agencyRecord(r);
      });
    }
    if(p.length===5&&p[4]==='cash-count'&&method==='POST'){
      const b=await body(req),key=recoveryKey(req);
      let counted;try{counted=parseCashCountMinor(b.countedMinor);}catch{throw bad('Invalid sample cash count');}
      return financialWrite(res,identity,w,key,'CASH_COUNT',[counted],201,async q=>{
        const [c]=await q('SELECT * FROM ops.record_agency_count($1,$2,$3,$4)',[owner,w.id,counted,key]);
        return agencyCount(c);
      });
    }
  }
  if(p[3]==='reports'&&p.length===5&&p[4]==='summary'&&method==='GET'&&w.kind==='BUSINESS'){
    const [summary]=await query(`SELECT
      COALESCE(SUM(pr.amount_minor),0)::text AS "grossMinor",
      COALESCE(SUM(pr.amount_minor) FILTER (WHERE o.outcome='SIMULATED_REFUNDED'),0)::text AS "refundMinor",
      COALESCE(SUM(pr.amount_minor) FILTER (WHERE o.outcome IS DISTINCT FROM 'SIMULATED_REFUNDED'),0)::text AS "netMinor",
      COALESCE(SUM(pr.amount_minor) FILTER (WHERE o.outcome='SIMULATED_SETTLED'),0)::text AS "settledMinor",
      COALESCE(SUM(pr.amount_minor) FILTER (WHERE o.outcome IS NULL),0)::text AS "awaitingSettlementMinor"
      FROM ops.payment_requests pr LEFT JOIN ops.collection_outcomes o ON o.request_id=pr.id AND o.workspace_id=pr.workspace_id
      WHERE pr.workspace_id=$1 AND pr.kind IN ('COLLECTION','QR') AND pr.state='SIMULATED_CONFIRMED'`,[w.id]);
    return respond(res,200,{...summary,currency:'TZS',sandbox:true});
  }
  if(p[3]==='requests'&&w.kind==='BUSINESS'){
    if(p.length===4&&method==='GET'){
      const rows=await query('SELECT pr.*,o.outcome AS financial_outcome FROM ops.payment_requests pr LEFT JOIN ops.collection_outcomes o ON o.request_id=pr.id AND o.workspace_id=pr.workspace_id WHERE pr.workspace_id=$1 AND pr.kind IN (\'COLLECTION\',\'QR\') ORDER BY pr.created_at DESC LIMIT 100',[w.id]);
      return respond(res,200,{requests:rows.map(share),sandbox:true});
    }
    if(p.length===4&&method==='POST'){
      const b=await body(req),key=recoveryKey(req);
      if(!['COLLECTION','QR'].includes(b.kind))throw bad('Unsupported request type');
      let amount;try{amount=parseMinor(b.amountMinor);}catch{throw bad('Invalid amount in TZS minor units');}
      const accountId=uuid(b.accountId),description=text(b.description,1,120);
      return financialWrite(res,identity,w,key,'COLLECTION_CREATE',[accountId,b.kind,amount,description],201,async q=>{
        const [r]=await q('SELECT * FROM ops.create_request($1,$2,$3,$4,$5,$6,$7)',[owner,w.id,accountId,b.kind,amount,description,key]);
        return share(r);
      });
    }
    if(p.length===6&&p[5]==='financial-outcome'&&method==='POST'){
      const b=await body(req);
      if(!['SIMULATED_SETTLED','SIMULATED_REFUNDED'].includes(b.outcome))throw bad('Explicit sample financial outcome required');
      const id=uuid(p[4]);
      return financialWrite(res,identity,w,recoveryKey(req),'COLLECTION_OUTCOME',[id,b.outcome],200,async q=>{
        const [o]=await q('SELECT * FROM ops.record_collection_outcome($1,$2,$3,$4)',[owner,w.id,id,b.outcome]);
        const [r]=await q('SELECT amount_minor FROM ops.payment_requests WHERE workspace_id=$1 AND id=$2',[w.id,id]);
        return {requestId:o.request_id,financialOutcome:o.outcome,amountMinor:r.amount_minor,occurredAt:o.occurred_at,sandbox:true};
      });
    }
    if(p.length===6&&p[5]==='simulate'&&method==='POST'){
      const b=await body(req);
      if(typeof b.success!=='boolean')throw bad('Explicit sample outcome required');
      const id=uuid(p[4]);
      return financialWrite(res,identity,w,recoveryKey(req),'COLLECTION_SIMULATE',[id,b.success],200,async q=>{
        const [r]=await q('SELECT * FROM ops.simulate_result($1,$2,$3,$4)',[owner,w.id,id,b.success]);
        return record(r);
      });
    }
  }
  throw notFound();
}
const server=http.createServer({requestTimeout:10000,headersTimeout:5000},async(req,res)=>{
  try{await route(req,res);}catch(e){
    if(res.headersSent){res.destroy();return;}
    if(e instanceof ProviderAuthError)return respond(res,e.status,{error:e.status===401?'Verified sandbox session required':'Sandbox identity service unavailable',sandbox:true});
    if(e instanceof SampleProviderError)return respond(res,400,{error:'Invalid sample provider request',sandbox:true});
    if(e instanceof ApiError)return respond(res,e.status,{error:e.message,sandbox:true});
    if(e.code==='P0004')return respond(res,401,{error:'Active session and fresh sign-in required',sandbox:true});
    if(e.code==='P0002')return respond(res,404,{error:'Not found',sandbox:true});
    if(e.code==='P0005')return respond(res,409,{error:'Review previous committed sample action first',code:'RECOVERY_REQUIRED',sandbox:true});
    if(e.code==='P0003'||e.code==='23505')return respond(res,409,{error:'Request conflict',sandbox:true});
    if(e.code==='23514'||e.code==='22P02'||e.code==='23502')return respond(res,400,{error:'Invalid request',sandbox:true});
    return respond(res,500,{error:'Sandbox service unavailable',sandbox:true});
  }
});
server.listen(Number(process.env.PORT||8080),'127.0.0.1');
