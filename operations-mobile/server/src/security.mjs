import {createHmac,timingSafeEqual} from 'node:crypto';
export const methods=Object.freeze(['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','Bank payment','Card payment']);
export const providers=Object.freeze(['M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom']);
export const uuidPattern=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function sandboxSubject(claims, allowed) {
  if(typeof claims.sub!=='string'||!claims.sub||claims.sub.length>256||claims.banned===true||
     claims.emailVerified!==true||!allowed.has(claims.sub)) throw new Error('sandbox identity not approved');
  return claims.sub;
}
export function signLink(id,secret) {
  if(!uuidPattern.test(id)||Buffer.byteLength(secret)<32) throw new Error('invalid link configuration');
  return id+'.'+createHmac('sha256',secret).update('operations-sandbox:'+id).digest('base64url');
}
export function verifyLink(token,secret) {
  const [id,mac,...extra]=token.split('.');
  if(extra.length||!id||!mac||!uuidPattern.test(id)||!(/^[A-Za-z0-9_-]{43}$/).test(mac)) return null;
  const expected=Buffer.from(signLink(id,secret));
  const actual=Buffer.from(token);
  return actual.length===expected.length&&timingSafeEqual(actual,expected)?id:null;
}
export function parseMinor(value) {
  if(typeof value!=='string'||!/^\d{5,10}$/.test(value)) throw new Error('amount must be minor units as a string');
  const amount=BigInt(value);
  if(amount<10000n||amount>1000000000n) throw new Error('amount out of sandbox range');
  return amount.toString();
}

export function parseCashCountMinor(value) {
  if(typeof value!=='string'||!/^\d{1,12}$/.test(value)||BigInt(value)>100000000000n)
    throw new Error('Invalid sample cash count');
  return BigInt(value).toString();
}

