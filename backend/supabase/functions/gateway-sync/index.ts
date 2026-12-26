// The one call a venue's camera box makes: camera states, events and interruptions go in (live or hours later), its cameras and the time come back.
// All rules live in the database (gateway_sync, migration 0017).
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { gatewayAllowed } from '../_shared/gateway.ts';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  if (Number(req.headers.get('content-length') ?? '0') > 512_000) return json({ error: 'too large' }, 413);
  const id = req.headers.get('x-gateway-id') ?? '';
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  if (!await gatewayAllowed(admin, id, req.headers.get('x-camera-gateway-token') ?? '', req.headers.get('x-gateway-version'))) return json({ error: 'unauthorized' }, 401);
  const body = await req.json().catch(() => null) as { events?: unknown; outages?: unknown; cameras?: unknown; taught?: unknown; quality?: unknown } | null;
  const events = body?.events ?? [], outages = body?.outages ?? [], cameras = body?.cameras ?? [];
  if (!Array.isArray(events) || !Array.isArray(outages) || !Array.isArray(cameras) || cameras.length > 50 || events.length > 100 || outages.length > 100) return json({ error: 'invalid payload' }, 400);
  const { data, error } = await admin.rpc('gateway_sync', { p_gateway: id, p_events: events, p_outages: outages, p_cameras: cameras });
  if (error) { console.error('gateway_sync failed', error.message); return json({ error: 'not stored' }, 503); }      // the box keeps everything and tries again
  if (typeof body?.taught === 'string' && body.taught.length <= 64) await admin.from('camera_gateways').update({ taught_version: body.taught }).eq('id', id).or(`taught_version.is.null,taught_version.neq.${/^[0-9a-z]+$/.test(body.taught) ? body.taught : 'none'}`);
  if (body?.quality && typeof body.quality === 'object' && !Array.isArray(body.quality)) await admin.rpc('gateway_quality', { p_gateway: id, p_quality: body.quality });
  return json(data);
});
