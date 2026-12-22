// Mint a short-lived signed URL only for a recording linked to an activity the caller can read.
// RLS validates owner scope or the employee's active, non-revoked venue session.
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const URL_TTL_SECONDS = 60;

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const authorization = req.headers.get('authorization');
  if (!authorization) return json({ error: 'unauthorized' }, 401);
  const { activityId } = await req.json().catch(() => ({}));
  if (typeof activityId !== 'string' || !UUID.test(activityId)) return json({ error: 'invalid activity id' }, 400);

  // First prove the caller can see the activity and obtain its linked evidence reference.
  const caller = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
    global: { headers: { Authorization: authorization } }, auth: { persistSession: false },
  });
  const { data: activity, error: activityError } = await caller.from('activity_records')
    .select('id,owner_id,location_id,evidence_recording_id').eq('id', activityId).maybeSingle();
  if (activityError || !activity) return json({ error: 'not found' }, 404);
  if (!activity.evidence_recording_id) return json({ error: 'evidence unavailable' }, 404);

  // Second query is also under caller RLS. Employee policy checks session revocation, venue,
  // expiry and the activity link. Owner policy remains owner-scoped.
  const { data: recording } = await caller.from('recordings')
    .select('id,owner_id,location_id,storage_path,deleted_at,expires_at')
    .eq('id', activity.evidence_recording_id).eq('location_id', activity.location_id).maybeSingle();
  if (!recording || recording.owner_id !== activity.owner_id) return json({ error: 'not found' }, 404);
  const remaining = Math.ceil((Date.parse(recording.expires_at) - Date.now()) / 1000);
  if (recording.deleted_at || remaining <= 0) return json({ error: 'recording expired' }, 410);

  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const ttl = Math.min(URL_TTL_SECONDS, remaining);
  const { data: signed, error } = await admin.storage.from('event-recordings').createSignedUrl(recording.storage_path, ttl);
  if (error || !signed) return json({ error: 'storage unavailable' }, 503);

  const encodedClaims = authorization.replace(/^Bearer\s+/i, '').split('.')[1] ?? '';
  const base64Claims = encodedClaims.replace(/-/g, '+').replace(/_/g, '/');
  const claims = JSON.parse(atob(base64Claims.padEnd(Math.ceil(base64Claims.length / 4) * 4, '='))) as Record<string, unknown>;
  const employee = claims.app_role === 'employee';
  await admin.from('audit_log').insert({ owner_id: recording.owner_id, location_id: recording.location_id,
    actor_type: employee ? 'employee' : 'owner', actor_id: typeof claims.sub === 'string' && UUID.test(claims.sub) ? claims.sub : null,
    action: 'recording.viewed', entity: 'recording', entity_id: recording.id,
    details: { activity_id: activity.id, signed_url_ttl_seconds: ttl } });
  return json({ url: signed.signedUrl, expiresInSeconds: ttl });
});
