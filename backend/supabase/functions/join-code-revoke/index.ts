import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { cors, json } from '../_shared/join.ts';
serve(async req=>{
 if(req.method==='OPTIONS') return new Response('ok',{headers:cors(req)}); if(req.method!=='POST') return json({error:'method not allowed'},405);
 const auth=req.headers.get('authorization'); if(!auth?.startsWith('Bearer ')) return json({error:'unauthorized'},401);
 const caller=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_ANON_KEY')!,{global:{headers:{Authorization:auth}}}); const {data:{user},error:ue}=await caller.auth.getUser(); if(ue||!user) return json({error:'unauthorized'},401);
 let b:any; try{b=await req.json()}catch{return json({error:'invalid json'},400)} if(typeof b.id!=='string') return json({error:'invalid id'},400);
 const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}});
 const {data,error}=await db.from('join_codes').update({revoked_at:new Date().toISOString()}).eq('id',b.id).eq('owner_id',user.id).is('revoked_at',null).select('id').maybeSingle(); if(error||!data) return json({error:'invitation not found or already revoked'},404);
 await db.from('audit_log').insert({owner_id:user.id,actor_type:'owner',actor_id:user.id,action:'join_code.revoked',entity:'join_code',entity_id:data.id,details:{}});
 return new Response(JSON.stringify({revoked:true,id:data.id}),{headers:{...cors(req),'content-type':'application/json','cache-control':'no-store'}});
});
