import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { hashPin,pinLookup,validatePinFormat } from '../_shared/pin.ts';
import { seal } from '../_shared/seal.ts';
import { cors,json,normalizeCode,sha256 } from '../_shared/join.ts';
serve(async req=>{
 if(req.method==='OPTIONS') return new Response('ok',{headers:cors(req)}); if(req.method!=='POST') return json({error:'method not allowed'},405);
 let b:any; try{b=await req.json()}catch{return json({error:'invalid json'},400)}
 if(typeof b.code!=='string'||typeof b.displayName!=='string'||typeof b.pin!=='string'||validatePinFormat(b.pin)!==null||b.displayName.trim().length<1||b.displayName.trim().length>80) return json({error:'invalid invitation or worker details'},400);
 const pepper=Deno.env.get('PIN_PEPPER'); if(!pepper||pepper.length<32) return json({error:'service unavailable'},503);
 const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false}}); const codeHash=await sha256(normalizeCode(b.code));
 const {data:invite}=await db.from('join_codes').select('owner_id,location_ids,expires_at,revoked_at,uses,max_uses').eq('code_hash',codeHash).maybeSingle();
 if(!invite||invite.revoked_at||new Date(invite.expires_at)<=new Date()||invite.uses>=invite.max_uses) return json({error:'invitation is invalid, expired, revoked, or exhausted'},401);
 const {data:allowed}=await db.rpc('tenant_allows',{p_owner:invite.owner_id,p_service:'workers'}); if(allowed!==true) return json({error:'workers are not part of this account'},403);
 const hashes:Record<string,string>={},lookups:Record<string,string>={}; for(const id of invite.location_ids){hashes[id]=await hashPin(b.pin);lookups[id]=await pinLookup(pepper,id,b.pin)}
 // only the owner can read the name later; what is stored is already encrypted
 const {data:key,error:keyError}=await db.rpc('owner_public_key',{p_owner:invite.owner_id}); if(keyError) return json({error:'service unavailable'},503);
 const name=key?await seal(key,b.displayName.trim()):b.displayName.trim();
 const {data,error}=await db.rpc('redeem_join_code',{p_code_hash:codeHash,p_display_name:name,p_pin_hashes:hashes,p_pin_lookups:lookups}); if(error) return json({error:'invitation could not be redeemed'},409);
 const {data:venues}=await db.from('locations').select('id,name').in('id',invite.location_ids);
 return new Response(JSON.stringify({joined:true,venues:venues??[],employeeIds:data.employee_ids,venueCount:data.location_ids.length}),{headers:{...cors(req),'content-type':'application/json','cache-control':'no-store'}});
});
