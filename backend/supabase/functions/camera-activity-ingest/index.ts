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
  // A visual pickup is an alert, never an automatic sale. Sales require POS confirmation.
  const classification = ['picked_up', 'removed_unverified', 'unknown_product'].includes(eventType) ? 'action_required' : 'suspicious';
  const productName = typeof body.variantId === 'string' && body.variantId.length <= 120 ? body.variantId : null;
  const title = eventType.replaceAll('_', ' ').replace(/^./, c => c.toUpperCase());
  const description = `On-device visual movement event. Verification: ${String(body.verification ?? 'unverified').slice(0, 32)}.`;
  const { error: insertError } = await admin.from('activity_records').upsert({
    id: sourceEventId, source_event_id: sourceEventId, owner_id: camera.owner_id, location_id: camera.location_id,
    camera_id: camera.id, camera_name: camera.name, product_name: productName, classification,
    title, description, occurred_at: new Date(occurred).toISOString(), confidence
  }, { onConflict: 'source_event_id', ignoreDuplicates: true });
  if (insertError) return json({ error: 'activity could not be stored' }, 503);
  return json({ accepted: true, activityId: sourceEventId, classification });
});
