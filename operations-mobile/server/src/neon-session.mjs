import {createHash} from 'node:crypto';
import {elonixSandbox} from './elonix-sandbox.mjs';
import {sandboxSubject} from './security.mjs';

// Retains the managed Neon Auth cookie + short-lived JWT approach used by the
// existing SurePesa auth_service.dart and auth-proxy.routes.ts. The upstream
// session cookie stays HttpOnly in a dedicated, host-only V2 cookie.
const upstreamName='__Secure-neon-auth.session_token';
export const browserCookieName='__Host-surepesa-ops-session';
const cookieValue=/^[A-Za-z0-9._~!$%&'()*+:\x2F=\x2D]{1,4096}$/;
export class ProviderAuthError extends Error {
  constructor(status){super('Sandbox identity service unavailable or unauthorized');this.status=status;}
}
function validateCookie(value){
  if(typeof value!=='string'||!cookieValue.test(value))throw new ProviderAuthError(401);
  return value;
}
export function readBrowserCookie(header){
  if(typeof header!=='string'||header.length>12000)throw new ProviderAuthError(401);
  const parts=header.split(';').map(x=>x.trim()).filter(x=>x.startsWith(browserCookieName+'='));
  if(parts.length!==1)throw new ProviderAuthError(401);
  return validateCookie(parts[0].slice(browserCookieName.length+1));
}
export function browserCookie(value){
  return browserCookieName+'='+validateCookie(value)+'; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=86400';
}
export const clearBrowserCookie=browserCookieName+'=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0';
export function upstreamCookie(headers){
  const matches=headers.getSetCookie().map(x=>x.split(';',1)[0].trim()).filter(x=>x.startsWith(upstreamName+'='));
  if(matches.length!==1)throw new ProviderAuthError(502);
  try{return validateCookie(matches[0].slice(upstreamName.length+1));}catch{throw new ProviderAuthError(502);}
}
export function sessionIdentity(data,claims,allowed,now=Date.now()){
  const owner=sandboxSubject(claims,allowed);
  const session=data?.session,user=data?.user;
  if(!session||!user||user.id!==owner||session.userId!==owner||
    user.emailVerified!==true||user.banned===true||
    typeof session.id!=='string'||!/^[A-Za-z0-9._:-]{1,256}$/.test(session.id))
    throw new ProviderAuthError(401);
  // Better Auth session freshness is measured by createdAt, never JWT iat
  // or mutable updatedAt. A newly created provider session is required for
  // enrollment and remote revocation under migration 004.
  if(typeof session.createdAt!=='string'||typeof session.expiresAt!=='string')
    throw new ProviderAuthError(401);
  const created=Date.parse(session.createdAt),expires=Date.parse(session.expiresAt);
  if(!Number.isFinite(created)||!Number.isFinite(expires)||created<=0||created>now+30000||
    expires<=now||expires<=created)throw new ProviderAuthError(401);
  return {owner,hash:createHash('sha256').update('operations-device:'+session.id).digest('hex'),
    authAt:new Date(created).toISOString()};
}
export function createNeonProvider({fetchImpl=fetch,origin,allowed,verifyJwt}){
  const base=elonixSandbox.authBase;
  async function call(path,{cookie,method='GET',body}={}){
    const headers={accept:'application/json'};
    if(cookie)headers.cookie=upstreamName+'='+validateCookie(cookie);
    if(method==='POST'){
      headers.origin=origin;
      headers['content-type']='application/json';
    }
    let response;
    try{response=await fetchImpl(base+'/'+path,{method,headers,
      ...(body===undefined?{}:{body:JSON.stringify(body)}),
      redirect:'error',signal:AbortSignal.timeout(5000)});}
    catch{throw new ProviderAuthError(503);}
    if(!response.ok)throw new ProviderAuthError(response.status===401||response.status===403||response.status===400?401:503);
    return response;
  }
  async function json(response){
    try{return await response.json();}catch{throw new ProviderAuthError(502);}
  }
  async function liveSession(cookie){
    // Reject a cached/revoked session rather than trusting a client-provided
    // session id or freshness timestamp.
    const result=await json(await call('get-session?disableCookieCache=true&disableRefresh=true',{cookie}));
    if(!result?.session||!result?.user)throw new ProviderAuthError(401);
    return result;
  }
  async function token(cookie){
    const data=await liveSession(cookie);
    const result=await json(await call('token',{cookie}));
    if(typeof result?.token!=='string'||result.token.length>11990)throw new ProviderAuthError(502);
    let claims;
    try{claims=await verifyJwt(result.token);}
    catch{throw new ProviderAuthError(401);}
    try{sessionIdentity(data,claims,allowed);}
    catch{throw new ProviderAuthError(401);}
    return result.token;
  }
  return {
    async verify(cookie,jwt){
      let claims;
      try{claims=await verifyJwt(jwt);sandboxSubject(claims,allowed);}
      catch{throw new ProviderAuthError(401);}
      const data=await liveSession(cookie);
      try{return sessionIdentity(data,claims,allowed);}
      catch{throw new ProviderAuthError(401);}
    },
    async signIn(email,password){
      const response=await call('sign-in/email',{method:'POST',body:{email,password}});
      const cookie=upstreamCookie(response.headers);
      // Do not return provider bodies or Set-Cookie headers directly.
      const jwt=await token(cookie);
      return {cookie,jwt};
    },
    token,
    async signOut(cookie){
      await call('sign-out',{method:'POST',cookie,body:{}});
    },
  };
}
