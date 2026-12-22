import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
// The link in invitation and password emails. It only forwards the phone to the app; the app uses the token (account-link).
// With a web address (Super Admin > Account > Web address, migration 0023) it opens the web version, which also offers the app on an iPhone.
// So mail scanners and chat previews that open links by themselves do not use the invitation up.
Deno.serve(async (req) => {
  const q = new URL(req.url).searchParams, token = q.get('t') ?? '', kind = q.get('k') ?? '', language = q.get('l') ?? 'en';
  const plain = (text: string, status = 200) => new Response(text, { status, headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });
  if (!/^[A-Za-z0-9_-]{20,200}$/.test(token) || !['invite', 'recovery'].includes(kind) || !/^[a-z]{2}$/.test(language)) return plain('This link is not complete. Please open it again from the email.', 400);
  const to = (location: string) => new Response(null, { status: 302, headers: { location, 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });
  const { data: web } = await createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } }).rpc('web_url');
  if (web) return to(`${web}/#/link?t=${token}&k=${kind}&l=${language}`);          // after the #: the web host never sees the token
  if (!/iPhone|iPad|iPod/.test(req.headers.get('user-agent') ?? '')) return plain('Please open this link on the iPhone that has the app installed.');
  return to(`stockvision://account?t=${token}&k=${kind}&l=${language}`);
});
