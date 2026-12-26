// Sends the waiting notifications to the phones. Called by the database the moment something happens; the key is the one of the cleanup job.
import { sendPush } from '../_shared/push.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
Deno.serve((req) => {
  const key = Deno.env.get('SWEEPER_KEY') ?? '';
  if (key.length < 32 || req.headers.get('x-sweeper-key') !== key) return new Response('forbidden', { status: 403 });
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const work = sendPush(db).catch((e) => console.error('push:', e instanceof Error ? e.message : 'failed'));
  // deno-lint-ignore no-explicit-any
  const runtime = (globalThis as any).EdgeRuntime; if (runtime?.waitUntil) { runtime.waitUntil(work); return new Response('ok'); }
  return work.then(() => new Response('ok'));
});
