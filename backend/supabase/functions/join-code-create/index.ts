import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { seal } from '../_shared/seal.ts';
import { cors, json, randomCode, sha256 } from '../_shared/join.ts';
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
 const expiry=new Date(b.expiresAt);
 if(!ids.length||ids.length>14||!permissions.length||!Number.isFinite(expiry.getTime())||expiry<=new Date()||expiry.getTime()>Date.now()+90*86400000||!Number.isInteger(b.maxUses)||b.maxUses<1||b.maxUses>100) return json({error:'invalid invitation settings'},400);
 const {data:locs,error:le}=await db.from('locations').select('id').eq('owner_id',user.id).in('id',ids); if(le||locs?.length!==ids.length) return json({error:'one or more venues are not owned by this account'},403);
 const label=String(b.label??'Worker invitation').slice(0,100), {data:key,error:ke}=await db.rpc('owner_public_key',{p_owner:user.id}); if(ke) return json({error:'could not create invitation'},500);
 const code=randomCode(), hash=await sha256(code); const {data,error}=await db.from('join_codes').insert({owner_id:user.id,code_hash:hash,label:key?await seal(key,label):label,scope:ids.length===1?'venue':'business',location_ids:ids,permissions,expires_at:expiry.toISOString(),max_uses:b.maxUses,created_by:user.id}).select('id,label,scope,location_ids,permissions,expires_at,max_uses').single();
 if(error) return json({error:'could not create invitation'},500);
 await db.from('audit_log').insert({owner_id:user.id,actor_type:'owner',actor_id:user.id,action:'join_code.created',entity:'join_code',entity_id:data.id,details:{scope:data.scope,location_count:ids.length,max_uses:b.maxUses}});
 return new Response(JSON.stringify({invitation:data,code}),{headers:{...cors(req),'content-type':'application/json','cache-control':'no-store'}});
});
