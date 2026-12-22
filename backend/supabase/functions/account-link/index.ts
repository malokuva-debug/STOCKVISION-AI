// For people who are not signed in yet: use the link from an email, or ask for a password email.
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { json, sha256 } from '../_shared/join.ts';
import { mailConfig, MailError, newLink, person, resetMail, sendOne } from '../_shared/mail.ts';

declare const EdgeRuntime: { waitUntil(p: Promise<unknown>): void } | undefined;
serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const body = await req.json().catch(() => ({})) as Record<string, unknown>;

  // Our link becomes a one-time token of the sign-in server, which the app exchanges for a session at once.
  if (body.action === 'use') {
    const token = String(body.token ?? ''), kind = String(body.kind ?? '');
    if (!/^[A-Za-z0-9_-]{20,200}$/.test(token) || (kind !== 'invite' && kind !== 'recovery')) return json({ error: 'link not valid' }, 400);
    const hash = await sha256(token);
    const { data: who, error } = await admin.rpc('mail_link_use', { p_hash: hash, p_kind: kind });
    if (error) return json({ error: 'unavailable' }, 503);
    if (!who?.email) return json({ error: 'link not valid' }, 410);
    // someone who was invited but got a password from the Super Admin meanwhile is already confirmed: then it works like a password email
    const { data: account } = await admin.auth.admin.getUserById(who.id);
    const type = kind === 'invite' && !account?.user?.email_confirmed_at ? 'invite' as const : 'recovery' as const;
    const made = await admin.auth.admin.generateLink({ type, email: who.email });
    if (made.error || !made.data.properties?.hashed_token) {
      console.error('link not exchanged:', made.error?.message);
      await admin.rpc('mail_link_release', { p_hash: hash });
      return json({ error: 'unavailable' }, 503);
    }
    return json({ type, token_hash: made.data.properties.hashed_token });
  }

  // Always the same answer, whether the email has an account or not.
  if (body.action === 'forgot') {
    const email = String(body.email ?? '').trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200) return json({ error: 'invalid email' }, 400);
    let config;
    try { config = await mailConfig(admin); } catch (e) { console.error('password email:', e instanceof MailError ? e.message : 'failed'); return json({ error: 'email not set up' }, 503); }
    const work = (async () => {
      const { data: id } = await admin.rpc('user_id_by_email', { p_email: email });
      const p = id ? await person(admin, id) : null;
      const link = p ? await newLink(admin, id, 'recovery', p.language, true) : null;
      if (p && link) await sendOne(config, p.email, resetMail(p, link));
    })().catch((e) => console.error('password email not sent:', e instanceof MailError ? e.message : 'failed'));
    if (typeof EdgeRuntime !== 'undefined') EdgeRuntime.waitUntil(work); else await work;
    return json({ ok: true });
  }
  return json({ error: 'unknown action' }, 400);
});
