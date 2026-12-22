// Tells a venue gateway which cameras it serves, including their addresses. Only for the gateway itself, only over its token.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { gatewayAllowed } from '../_shared/gateway.ts';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
Deno.serve(async (req) => {
  if (req.method !== 'GET') return json({ error: 'method not allowed' }, 405);
  const id = req.headers.get('x-gateway-id') ?? '';
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  if (!await gatewayAllowed(admin, id, req.headers.get('x-camera-gateway-token') ?? '', req.headers.get('x-gateway-version'))) return json({ error: 'unauthorized' }, 401);
  const { data, error } = await admin.rpc('gateway_config', { p_id: id });
  if (error || !data) return json({ error: 'configuration unavailable' }, 503);
  return json(data);
});
