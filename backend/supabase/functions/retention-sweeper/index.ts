// Permanently deletes event recordings once their mandatory 48-hour retention window expires.
// Schedule every 5 minutes; signed playback is denied at the expiry instant, before physical cleanup.
// Also trims the short-lived diagnostic tables.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

Deno.serve(async (req) => {
  // only the scheduler (holding the service key) may call this
  if (req.headers.get('authorization') !== `Bearer ${Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')}`) {
    return new Response('forbidden', { status: 403 });
  }
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const nowIso = new Date().toISOString();
  const { data: due, error } = await db.from('recordings')
    .select('id, owner_id, location_id, storage_path')
    .is('deleted_at', null).eq('preserved', false).lte('expires_at', nowIso).limit(200);
  if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500 });

  let deleted = 0, failed = 0;
  for (const r of due ?? []) {
    const { error: rmError } = await db.storage.from('event-recordings').remove([r.storage_path]);
    if (rmError) {
      failed++;
      await db.from('recordings').update({ deletion_status: 'failed' }).eq('id', r.id);   // retried on the next run
      continue;
    }
    await db.from('recordings').update({ deleted_at: new Date().toISOString(), deletion_status: 'deleted' }).eq('id', r.id);
    await db.from('audit_log').insert({ owner_id: r.owner_id, location_id: r.location_id, actor_type: 'system',
      action: 'recording.expired_deleted', entity: 'recording', entity_id: r.id });
    deleted++;
  }
  // activities disappear from every screen at 48 h (RLS); this removes the rows themselves
  const { data: activitiesDeleted, error: pruneError } = await db.rpc('prune_expired_activity_records');
  if (pruneError) console.error('activity pruning failed', pruneError.message);
  // diagnostics: detections 7 days, PIN attempts 30 days
  await db.from('ai_detections').delete().lt('detected_at', new Date(Date.now() - 7 * 86400_000).toISOString());
  await db.from('pin_attempts').delete().lt('attempted_at', new Date(Date.now() - 30 * 86400_000).toISOString());
  return new Response(JSON.stringify({ deleted, failed, activitiesDeleted }), { headers: { 'content-type': 'application/json' } });
});
