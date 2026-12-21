// Phase 5.17: trusted gateway polling for newly-created AI activity records.
// Activities are scoped to cameras assigned to the authenticated gateway. The gateway
// token is never returned and no customer credentials are exposed.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
function constantTimeEqual(a: string, b: string): boolean { let diff = a.length ^ b.length; for (let i=0;i<Math.max(a.length,b.length);i++) diff |= (a.charCodeAt(i)||0) ^ (b.charCodeAt(i)||0); return diff === 0; }
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
Deno.serve(async (req) => {
  if (req.method !== 'GET') return json({ error: 'method not allowed' }, 405);
  const gatewayId = req.headers.get('x-gateway-id') ?? '';
  let tokens: Record<string,string> = {};
  try { tokens = JSON.parse(Deno.env.get('CAMERA_GATEWAY_TOKENS_JSON') ?? '{}'); } catch { return json({ error: 'gateway token configuration invalid' }, 503); }
  const expected = tokens[gatewayId] ?? Deno.env.get('CAMERA_GATEWAY_SHARED_TOKEN') ?? '';
  if (!gatewayId || gatewayId.length > 120 || !expected || !constantTimeEqual(req.headers.get('x-camera-gateway-token') ?? '', expected)) return json({ error: 'unauthorized' }, 401);
  const url = new URL(req.url);
  const rawCursor = url.searchParams.get('cursor');
  let cursorAt = new Date(Date.now() - 48 * 60 * 60_000).toISOString(), cursorId = '00000000-0000-0000-0000-000000000000';
  if (rawCursor) {
    try {
      const cursor = JSON.parse(atob(rawCursor));
      if (!cursor || !Number.isFinite(Date.parse(cursor.at)) || !UUID.test(cursor.id)) return json({ error: 'invalid cursor' }, 400);
      cursorAt = new Date(cursor.at).toISOString(); cursorId = cursor.id;
    } catch { return json({ error: 'invalid cursor' }, 400); }
  }
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const { data: cameras, error: cameraError } = await admin.from('cameras').select('id').eq('gateway_id', gatewayId).eq('is_active', true);
  if (cameraError) return json({ error: 'camera lookup failed' }, 503);
  const cameraIds = (cameras ?? []).map((camera: {id:string}) => camera.id);
  if (!cameraIds.length) return json({ events: [], nextCursor: rawCursor ?? null });
  const { data, error } = await admin.from('activity_records')
    .select('id,camera_id,occurred_at')
    .in('camera_id', cameraIds)
    .gte('occurred_at', new Date(Date.now() - 48 * 60 * 60_000).toISOString())
    .gte('occurred_at', cursorAt)
    .order('occurred_at', { ascending: true }).order('id', { ascending: true }).limit(100);
  if (error) return json({ error: 'activity lookup failed' }, 503);
  const rows = (data ?? []).filter((row: {id:string;occurred_at:string}) => Date.parse(row.occurred_at) > Date.parse(cursorAt) || (Date.parse(row.occurred_at) === Date.parse(cursorAt) && row.id > cursorId));
  const events = rows.map((row: {id:string;camera_id:string;occurred_at:string}) => ({ activity_record_id: row.id, camera_id: row.camera_id, occurred_at: row.occurred_at }));
  const last = rows.at(-1);
  const nextCursor = last ? btoa(JSON.stringify({ at: last.occurred_at, id: last.id })) : (rawCursor ?? null);
  return json({ events, nextCursor });
});
