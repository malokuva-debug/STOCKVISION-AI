// Step 1, without a PIN: is this email invited with this code, and to which venues? Step 2, with a PIN: join.
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { hashPin, pinLookup, validatePinFormat } from '../_shared/pin.ts';
import { cors, json, normalizeCode } from '../_shared/join.ts';
import { attempt, cleanEmail, codeHash, emailLookup } from '../_shared/worker.ts';

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  let b: Record<string, unknown>; try { b = await req.json(); } catch { return json({ error: 'invalid json' }, 400); }
  const email = cleanEmail(b.email), code = typeof b.code === 'string' ? normalizeCode(b.code) : '', pin = b.pin;
  if (!email || code.length < 6 || code.length > 40) return json({ error: 'invitation is invalid' }, 401);
  if (pin !== undefined && (typeof pin !== 'string' || validatePinFormat(pin) !== null)) return json({ error: 'pin not allowed' }, 400);
  const pepper = Deno.env.get('PIN_PEPPER'); if (!pepper || pepper.length < 32) return json({ error: 'service unavailable' }, 503);
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const lookup = await emailLookup(pepper, email), hash = await codeHash(pepper, email, code), tried = await attempt(db, req, `code|${lookup}`);
  if (tried.wait > 0) return new Response(JSON.stringify({ error: 'too many attempts', retryAfterSeconds: tried.wait }), { status: 429, headers: { ...cors(req), 'content-type': 'application/json', 'retry-after': String(tried.wait) } });
  const { data: invite } = await db.from('join_codes').select('owner_id, location_ids, expires_at, revoked_at, uses, max_uses').eq('code_hash', hash).eq('email_lookup', lookup).maybeSingle();
  if (!invite || invite.revoked_at || new Date(invite.expires_at) <= new Date() || invite.uses >= invite.max_uses) return json({ error: 'invitation is invalid, expired, revoked, or exhausted' }, 401);
  await tried.ok();
  const { data: allowed } = await db.rpc('tenant_allows', { p_owner: invite.owner_id, p_service: 'workers' }); if (allowed !== true) return json({ error: 'workers are not part of this account' }, 403);
  const { data: venues } = await db.from('locations').select('id, name').in('id', invite.location_ids).order('name');
  const answer = (body: Record<string, unknown>) => new Response(JSON.stringify({ ...body, venues: venues ?? [] }), { headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
  if (typeof pin !== 'string') return answer({ valid: true });
  const lookups: Record<string, string> = {}; for (const id of invite.location_ids) lookups[id] = await pinLookup(pepper, id, `${email}:${pin}`);
  const { error } = await db.rpc('redeem_join_code', { p_code_hash: hash, p_email_lookup: lookup, p_pin_hash: await hashPin(pin), p_pin_lookups: lookups });
  if (error) { console.error('redeem_join_code', error.message); return json({ error: 'invitation could not be redeemed' }, error.code === 'P0002' ? 401 : 503); }
  return answer({ joined: true });
});
