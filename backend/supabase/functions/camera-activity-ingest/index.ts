// Trusted ingestion for on-device AI movement events. Never trust client-supplied owner_id.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const allowed = new Set(['placed', 'picked_up', 'moved', 'returned', 'removed_unverified', 'unknown_product']);
Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const authHeader = req.headers.get('authorization') ?? '';
  if (!authHeader.startsWith('Bearer ')) return json({ error: 'authentication required' }, 401);
  const url = Deno.env.get('SUPABASE_URL')!, anon = Deno.env.get('SUPABASE_ANON_KEY')!, service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const userClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ error: 'invalid session' }, 401);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: 'invalid JSON' }, 400); }
  const sourceEventId = String(body.sourceEventId ?? ''), cameraId = String(body.cameraId ?? ''), locationId = String(body.locationId ?? ''), eventType = String(body.eventType ?? ''), occurredAt = String(body.occurredAt ?? '');
  if (![sourceEventId, cameraId, locationId].every(v => UUID.test(v)) || !allowed.has(eventType) || !Number.isFinite(Date.parse(occurredAt))) return json({ error: 'invalid event fields' }, 400);
  const occurred = Date.parse(occurredAt), now = Date.now();
  if (occurred < now - 48 * 60 * 60_000 || occurred > now + 2 * 60_000) return json({ error: 'event timestamp outside allowed window' }, 400);
  const confidence = Number(body.confidence);
  if (!Number.isFinite(confidence) || confidence < 0 || confidence > 1) return json({ error: 'invalid confidence' }, 400);
  const admin = createClient(url, service, { auth: { persistSession: false } });
  const { data: camera, error: cameraError } = await admin.from('cameras').select('id,owner_id,location_id,name,kind,is_active').eq('id', cameraId).eq('location_id', locationId).eq('owner_id', userData.user.id).maybeSingle();
  if (cameraError || !camera || !camera.is_active || camera.kind !== 'phone') return json({ error: 'camera is not available to this owner and venue' }, 403);
  // All classification rules live in the database (ingest_camera_event, migration 0014) and are tested there.
  // The phone cannot tell whether an order is complete, so without a fill state nothing can become a sale.
  const fill = ['full', 'partial', 'empty'].includes(String(body.fillState)) ? String(body.fillState) : 'unknown';
  const item = typeof body.variantId === 'string' && UUID.test(body.variantId) ? body.variantId : null;
  const track = typeof body.trackKey === 'string' && body.trackKey.length > 0 && body.trackKey.length <= 80 ? body.trackKey : null;
  const { data, error } = await admin.rpc('ingest_camera_event', {
    p_event: sourceEventId, p_camera: camera.id, p_type: eventType, p_occurred: new Date(Math.min(occurred, now)).toISOString(),
    p_confidence: confidence, p_item: item, p_track: track, p_fill: fill, p_stable_ms: Math.min(3_600_000, Math.max(0, Math.trunc(Number(body.stableMs) || 0))),
  });
  if (error) { console.error(error.message); return json({ error: 'activity could not be stored' }, 503); }
  return json({ accepted: true, activityId: data?.activity_id ?? null, outcome: data?.outcome });
});
