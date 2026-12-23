import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { seal } from '../_shared/seal.ts';
import { cors, json, normalizeCode } from '../_shared/join.ts';
import { cleanEmail, codeHash, emailLookup, workerCode } from '../_shared/worker.ts';
// One invitation is for one person: name, email, code. The code only works together with the email.
serve(async req => {
 if(req.method==='OPTIONS') return new Response('ok',{headers:cors(req)}); if(req.method!=='POST') return json({error:'method not allowed'},405);
 const auth=req.headers.get('authorization'); if(!auth?.startsWith('Bearer ')) return json({error:'unauthorized'},401);
 const url=Deno.env.get('SUPABASE_URL')!, anon=Deno.env.get('SUPABASE_ANON_KEY')!, service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
 const caller=createClient(url,anon,{global:{headers:{Authorization:auth}}}); const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user) return json({error:'unauthorized'},401);
 const db=createClient(url,service,{auth:{persistSession:false}}); const {data:owner}=await db.from('owners').select('id').eq('id',user.id).maybeSingle(); if(!owner) return json({error:'owner account required'},403);
 const {data:active}=await db.rpc('tenant_allows',{p_owner:user.id,p_service:'workers'}); if(active!==true) return json({error:'workers are not part of this account'},403);
 let b:any; try{b=await req.json()}catch{return json({error:'invalid json'},400)}
 const ids=[...new Set(Array.isArray(b.locationIds)?b.locationIds.filter((x:unknown)=>typeof x==='string'):[])];
 const allowed=new Set(['activities.view','activities.acknowledge','activities.resolve','activities.note','camera.view','camera.use','inventory.view','products.register']);
 const permissions=[...new Set(Array.isArray(b.permissions)?b.permissions.filter((p:unknown)=>typeof p==='string'&&allowed.has(p as string)):['activities.view','camera.view'])];
 const expiry=new Date(b.expiresAt), name=String(b.name??'').trim(), email=cleanEmail(b.email), pepper=Deno.env.get('PIN_PEPPER')??'';
 if(pepper.length<32) return json({error:'service unavailable'},503); if(!name||name.length>80||!email) return json({error:'name and email required'},400);
 if(!ids.length||ids.length>14||!permissions.length||!Number.isFinite(expiry.getTime())||expiry<=new Date()||expiry.getTime()>Date.now()+90*86400000) return json({error:'invalid invitation settings'},400);
 const {data:locs,error:le}=await db.from('locations').select('id').eq('owner_id',user.id).in('id',ids); if(le||locs?.length!==ids.length) return json({error:'one or more venues are not owned by this account'},403);
 const {data:key,error:ke}=await db.rpc('owner_public_key',{p_owner:user.id}); if(ke) return json({error:'could not create invitation'},500);
 const text=(t:string)=>key?seal(key,t):Promise.resolve(t), code=workerCode(), lookup=await emailLookup(pepper,email);
 // a new invitation replaces an older one for the same person
 const {error:oldError}=await db.from('join_codes').update({revoked_at:new Date().toISOString()}).eq('owner_id',user.id).eq('email_lookup',lookup).is('revoked_at',null); if(oldError) return json({error:'could not create invitation'},500);
 const {data,error}=await db.from('join_codes').insert({owner_id:user.id,code_hash:await codeHash(pepper,email,normalizeCode(code)),label:await text(name),email:await text(email),email_lookup:lookup,scope:ids.length===1?'venue':'business',location_ids:ids,permissions,expires_at:expiry.toISOString(),max_uses:1,created_by:user.id}).select('id,scope,location_ids,permissions,expires_at').single();
 if(error) return json({error:'could not create invitation'},500);
 await db.from('audit_log').insert({owner_id:user.id,actor_type:'owner',actor_id:user.id,action:'join_code.created',entity:'join_code',entity_id:data.id,details:{scope:data.scope,location_count:ids.length}});
 return new Response(JSON.stringify({invitation:data,code}),{headers:{...cors(req),'content-type':'application/json','cache-control':'no-store'}});
});
