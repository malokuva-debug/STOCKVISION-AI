// The pictures a venue's camera box compares with: what this venue sells, each picture with a link that works for one hour.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { gatewayAllowed } from '../_shared/gateway.ts';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
interface Picture { id: string; path?: string; state: string; url?: string }
Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const id = req.headers.get('x-gateway-id') ?? '';
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  if (!await gatewayAllowed(admin, id, req.headers.get('x-camera-gateway-token') ?? '', req.headers.get('x-gateway-version'))) return json({ error: 'unauthorized' }, 401);
  const { data, error } = await admin.rpc('gateway_examples', { p_gateway: id });
  if (error) { console.error('gateway_examples failed', error.message); return json({ error: 'temporarily unavailable' }, 503); }
  const all = (data.products as { pictures: Picture[] }[]).flatMap((p) => p.pictures);
  for (let i = 0; i < all.length; i += 500) {
    const part = all.slice(i, i + 500), { data: urls, error: failed } = await admin.storage.from('reference-images').createSignedUrls(part.map((p) => p.path!), 3600);
    if (failed || !urls) { console.error('links failed', failed?.message); return json({ error: 'temporarily unavailable' }, 503); }
    part.forEach((p, n) => { p.url = urls[n]?.signedUrl; delete p.path; });          // a missing file has no link; the box goes on without it
  }
  const model = data.model as { sha: string; path?: string; url?: string } | undefined;          // the trained network, if there is one
  if (model?.path) {
    const { data: link, error: failed } = await admin.storage.from('reference-images').createSignedUrl(model.path, 3600);
    if (failed || !link) { console.error('network link failed', failed?.message); return json({ error: 'temporarily unavailable' }, 503); }
    model.url = link.signedUrl; delete model.path;
  }
  return json(data);
});
