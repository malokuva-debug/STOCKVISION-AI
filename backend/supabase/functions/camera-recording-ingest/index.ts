// Phase 5.15: gateway-only upload endpoint. Never expose Storage write credentials to iOS.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function constantTimeEqual(a: string, b: string): boolean { let diff = a.length ^ b.length; for (let i=0;i<Math.max(a.length,b.length);i++) diff |= (a.charCodeAt(i)||0) ^ (b.charCodeAt(i)||0); return diff === 0; }
Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const cameraId = req.headers.get('x-camera-id') ?? '', gatewayId = req.headers.get('x-gateway-id') ?? '', segmentId = req.headers.get('x-segment-id') ?? '';
  const activityRecordId = req.headers.get('x-activity-record-id');
  const recordingKind = req.headers.get('x-recording-kind') === 'event_clip' ? 'event_clip' : 'segment';
  if (activityRecordId && !UUID.test(activityRecordId)) return json({ error: 'invalid activity id' }, 400);
  let tokenMap: Record<string, string> = {};
  try { tokenMap = JSON.parse(Deno.env.get('CAMERA_GATEWAY_TOKENS_JSON') ?? '{}'); } catch { return json({ error: 'gateway token configuration invalid' }, 503); }
  const expected = tokenMap[gatewayId] ?? Deno.env.get('CAMERA_GATEWAY_SHARED_TOKEN') ?? '';
  if (!expected || !constantTimeEqual(req.headers.get('x-camera-gateway-token') ?? '', expected)) return json({ error: 'unauthorized' }, 401);
  const startedAt = req.headers.get('x-started-at') ?? '', endedAt = req.headers.get('x-ended-at') ?? '';
  const contentType = req.headers.get('content-type')?.split(';')[0] ?? '';
  if (!UUID.test(cameraId) || !UUID.test(segmentId) || gatewayId.length < 3 || gatewayId.length > 120 ||
      (recordingKind === 'event_clip' ? contentType !== 'video/mp4' : contentType !== 'video/mp2t')) return json({ error: 'invalid metadata' }, 400);
  const start = Date.parse(startedAt), end = Date.parse(endedAt);
  if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start || end-start > 5*60*1000 || end > Date.now()+5*60*1000) return json({ error: 'invalid recording interval' }, 400);
  const length = Number(req.headers.get('content-length') ?? '0');
  if (!Number.isFinite(length) || length <= 0 || length > 250*1024*1024) return json({ error: 'segment size limit exceeded' }, 413);
  const bytes = new Uint8Array(await req.arrayBuffer());
  if (!bytes.length || bytes.length > 250*1024*1024) return json({ error: 'segment size limit exceeded' }, 413);
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const { data: camera, error: cameraError } = await admin.from('cameras').select('id,owner_id,location_id,gateway_id,is_active').eq('id', cameraId).maybeSingle();
  if (cameraError) return json({ error: 'camera lookup failed' }, 503);
  if (!camera || !camera.is_active || camera.gateway_id !== gatewayId) return json({ error: 'camera not assigned to this gateway' }, 403);
  if (recordingKind === 'event_clip') {
    if (!activityRecordId) return json({ error: 'event clip requires activity id' }, 400);
    const { data: activity, error: activityError } = await admin.from('activity_records')
      .select('id').eq('id', activityRecordId).eq('owner_id', camera.owner_id)
      .eq('location_id', camera.location_id).eq('camera_id', camera.id).maybeSingle();
    if (activityError) return json({ error: 'activity lookup failed' }, 503);
    if (!activity) return json({ error: 'activity does not belong to this camera' }, 403);
  }
  const { data: existing } = await admin.from('recordings').select('id').eq('gateway_segment_id', segmentId).maybeSingle();
  if (existing) return json({ accepted: true, duplicate: true, recordingId: existing.id });
  const path = `${camera.owner_id}/${camera.location_id}/${camera.id}/${segmentId}.${recordingKind === 'event_clip' ? 'mp4' : 'ts'}`;
  const { error: uploadError } = await admin.storage.from('event-recordings').upload(path, new Blob([bytes], { type: recordingKind === 'event_clip' ? 'video/mp4' : 'video/mp2t' }), { contentType: recordingKind === 'event_clip' ? 'video/mp4' : 'video/mp2t', upsert: false });
  if (uploadError) return json({ error: 'private storage upload failed' }, 503);
  const { data: recording, error: insertError } = await admin.from('recordings').insert({
    owner_id: camera.owner_id, location_id: camera.location_id, camera_id: camera.id,
    storage_path: path, started_at: new Date(start).toISOString(), ended_at: new Date(end).toISOString(),
    size_bytes: bytes.byteLength, gateway_segment_id: segmentId, recording_kind: recordingKind, activity_record_id: activityRecordId,
  }).select('id').single();
  if (insertError || !recording) {
    await admin.storage.from('event-recordings').remove([path]);
    return json({ error: 'recording metadata could not be saved' }, 503);
  }
  return json({ accepted: true, duplicate: false, recordingId: recording.id }, 201);
});
