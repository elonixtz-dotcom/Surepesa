// Verified ownership: Elonix Primary, SUREPESA development branch.
// Public endpoint identifiers only. Never put passwords or tokens in this file.
// Changes to the approved target require an explicit reviewed configuration change.
export const elonixSandbox=Object.freeze({
  projectId:'super-king-25830398',
  branchId:'br-divine-frost-b5748zf2',
  branchName:'dev-mvp-v2',
  database:'operations_mobile_sandbox',
  dbHost:'ep-late-resonance-b5n6k3rb.c-7.us-east-2.aws.neon.tech',
  authBase:'https://ep-late-resonance-b5n6k3rb.neonauth.c-7.us-east-2.aws.neon.tech/neondb/auth',
  jwks:'https://ep-late-resonance-b5n6k3rb.neonauth.c-7.us-east-2.aws.neon.tech/neondb/auth/.well-known/jwks.json',
});

export function validateElonixSandbox(databaseUrl,issuerValue,jwksValue){
  let db,issuer,jwks;
  try{
    db=new URL(databaseUrl);
    issuer=new URL(issuerValue);
    jwks=new URL(jwksValue);
    if(!['postgres:','postgresql:'].includes(db.protocol)||
       db.hostname!==elonixSandbox.dbHost||
       (db.port&&db.port!=='5432')||
       decodeURIComponent(db.pathname)!=='/'+elonixSandbox.database||
       !db.username||!db.password||db.hash||
       db.searchParams.getAll('sslmode').length!==1||
       db.searchParams.get('sslmode')!=='verify-full')throw new Error();
    // Do not permit connection parameters to override the pinned endpoint,
    // database or TLS policy. Allow the optional Neon channel-binding setting.
    for(const [k,v] of db.searchParams){
      if(k==='sslmode')continue;
      if(k!=='channel_binding'||v!=='require'||db.searchParams.getAll(k).length!==1)throw new Error();
    }
  }catch{
    throw new Error('Database must use the approved Elonix SUREPESA sandbox endpoint and verified TLS');
  }
  const base=new URL(elonixSandbox.authBase);
  // The actual issuer string still needs a verified provider-token contract.
  // Only the approved Auth origin/base path is eligible; JWT verification
  // additionally requires an exact configured issuer and audience.
  if(issuer.origin!==base.origin||issuer.username||issuer.password||issuer.search||issuer.hash||
     !['/',base.pathname,base.pathname+'/'].includes(issuer.pathname)||
     jwks.href!==elonixSandbox.jwks){
    throw new Error('Authentication must use the approved Elonix SUREPESA development Auth endpoint');
  }
  return {dbUrl:db,issuer:issuerValue,jwksUrl:jwks};
}
