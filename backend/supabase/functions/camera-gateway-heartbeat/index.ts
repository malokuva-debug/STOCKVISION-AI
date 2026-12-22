// Gateway-only health callback.
// A gateway may report health only for cameras explicitly assigned to its gateway_id.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { gatewayAllowed } from '../_shared/gateway.ts';

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'content-type': 'application/json' },
});
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validState = new Set(['connecting', 'online', 'offline', 'error']);

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const supplied = req.headers.get('x-camera-gateway-token') ?? '';
  const body = await req.json().catch(() => null) as Record<string, unknown> | null;
  if (!body || typeof body.cameraId !== 'string' || !UUID.test(body.cameraId)
      || typeof body.gatewayId !== 'string' || body.gatewayId.length < 3 || body.gatewayId.length > 120
      || typeof body.state !== 'string' || !validState.has(body.state)
      || (body.errorCode !== undefined && (typeof body.errorCode !== 'string' || body.errorCode.length > 80))
      || (body.gatewayVersion !== undefined && (typeof body.gatewayVersion !== 'string' || body.gatewayVersion.length > 40))) {
    return json({ error: 'invalid payload' }, 400);
  }
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  });
  if (!await gatewayAllowed(admin, body.gatewayId, supplied, body.gatewayVersion as string | undefined)) return json({ error: 'unauthorized' }, 401);
  const { data: camera, error: lookupError } = await admin.from('cameras')
    .select('id,owner_id,location_id,gateway_id,is_active,connection_state,last_error_code').eq('id', body.cameraId).maybeSingle();
  if (lookupError) return json({ error: 'camera lookup failed' }, 503);
  if (!camera || !camera.is_active || camera.gateway_id !== body.gatewayId) return json({ error: 'camera not assigned to this gateway' }, 403);

  const observedAt = new Date().toISOString();
  const state = body.state as string;
  const errorCode = typeof body.errorCode === 'string' ? body.errorCode : null;
  const gatewayVersion = typeof body.gatewayVersion === 'string' ? body.gatewayVersion : null;
  const { error: updateError } = await admin.from('cameras').update({
    status: state === 'online' ? 'online' : state === 'offline' || state === 'error' ? 'offline' : 'unknown',
    connection_state: state, last_seen_at: state === 'online' ? observedAt : undefined,
    last_health_check_at: observedAt, last_error_code: errorCode, gateway_version: gatewayVersion,
  }).eq('id', camera.id).eq('gateway_id', body.gatewayId);
  if (updateError) return json({ error: 'camera update failed' }, 503);

  // the history keeps changes, not every 15-second report
  if (camera.connection_state === state && camera.last_error_code === errorCode) return json({ accepted: true, observedAt });
  const { error: eventError } = await admin.from('camera_connection_events').insert({
    owner_id: camera.owner_id, location_id: camera.location_id, camera_id: camera.id,
    gateway_id: body.gatewayId, state, error_code: errorCode, gateway_version: gatewayVersion,
    observed_at: observedAt,
  });
  if (eventError) return json({ error: 'health event could not be recorded' }, 503);
  return json({ accepted: true, observedAt });
});
