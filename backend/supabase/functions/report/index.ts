// A revenue report as PDF, the same for the app and the web version. The numbers are asked for with the caller's own sign-in,
// so the database decides: an owner only gets the own sales, a Super Admin only what Gastro Smart received.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { json } from '../_shared/join.ts';
import { adminPdf, type AdminReport, ownerPdf, type OwnerReport } from '../_shared/reports.ts';
import { serve } from '../_shared/web.ts';

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const caller = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: req.headers.get('authorization') ?? '' } }, auth: { persistSession: false } });
  const b = await req.json().catch(() => ({})) as Record<string, unknown>, day = /^\d{4}-\d{2}-\d{2}$/, language = b.language === 'en' ? 'en' as const : 'sq' as const;
  if (typeof b.from !== 'string' || typeof b.to !== 'string' || !day.test(b.from) || !day.test(b.to)) return json({ error: 'invalid period' }, 400);
  let zone = String(b.timezone ?? 'Europe/Belgrade'), parts: Record<string, string>;
  const clock = (z: string) => Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: z, day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date()).map((p) => [p.type, p.value]));
  try { parts = clock(zone); } catch { zone = 'UTC'; parts = clock(zone); }
  const created = `${parts.day}.${parts.month}.${parts.year} ${parts.hour}:${parts.minute}`, admin = b.kind === 'admin';
  const { data, error } = admin ? await caller.rpc('admin_report', { p_from: b.from, p_to: b.to, p_timezone: zone }) : await caller.rpc('owner_report', { p_from: b.from, p_to: b.to, p_location: typeof b.location === 'string' ? b.location : null });
  if (error) { const status = ({ '42501': 403, '22023': 400, 'P0002': 404, '22008': 400, '22P02': 400 } as Record<string, number>)[error.code] ?? 503; if (status === 503) console.error('report:', error.message); return json({ error: 'report not available' }, status); }
  const pdf = admin ? await adminPdf(data as AdminReport, language, created, zone) : await ownerPdf(data as OwnerReport, language, created);
  return new Response(pdf as Uint8Array<ArrayBuffer>, { headers: { 'content-type': 'application/pdf', 'cache-control': 'no-store', 'content-disposition': `attachment; filename="Gastro-Smart-${b.from}-${b.to}.pdf"` } });
});
