// The Super Admin actions that need the auth server or send email: invite a customer, new password, test email, announcements.
// Everything else the Super Admin does goes through database functions (migration 0016).
import { ICON_CID, ICON_PNG } from '../_shared/mail-icon.ts';
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { inviteMail, mailConfig, mailer, MailError, newLink, person, resetMail, sendOne } from '../_shared/mail.ts';
import { type Announcement, announcementMail, languageOf, type Person } from '../_shared/mail-templates.ts';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function temporaryPassword(): string {       // 14 characters without look-alikes, about 80 bits
  const abc = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789', out: string[] = [];
  while (out.length < 14) for (const b of crypto.getRandomValues(new Uint8Array(32))) if (b < 256 - 256 % abc.length && out.length < 14) out.push(abc[b % abc.length]);
  return out.join('');
}
/** Removes every file below a folder. Throws when something is left. */
// deno-lint-ignore no-explicit-any
async function emptyFolder(admin: any, bucket: string, folder: string): Promise<void> {
  for (;;) {
    const { data, error } = await admin.storage.from(bucket).list(folder, { limit: 100 });
    if (error) throw new Error(`${bucket}: ${error.message}`);
    if (!data?.length) return;
    const files = data.filter((f: { id: string | null }) => f.id).map((f: { name: string }) => `${folder}/${f.name}`), folders = data.filter((f: { id: string | null }) => !f.id);
    for (const f of folders) await emptyFolder(admin, bucket, `${folder}/${f.name}`);
    if (files.length) { const { data: gone, error: removeError } = await admin.storage.from(bucket).remove(files); if (removeError || !gone?.length) throw new Error(`${bucket}: ${removeError?.message ?? 'nothing removed'}`); }
    else if (data.length < 100) return;       // only folders, and they are empty now
  }
}
serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const authorization = req.headers.get('authorization') ?? '';
  const url = Deno.env.get('SUPABASE_URL')!;
  const caller = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } });
  // asks the auth server, so a role that was taken away stops working at once
  const { data: { user } } = await caller.auth.getUser();
  if (user?.app_metadata?.platform_role !== 'super_admin') return json({ error: 'forbidden' }, 403);
  const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const body = await req.json().catch(() => ({})) as Record<string, unknown>;
  const password = temporaryPassword();
  const log = (owner: string, action: string, details = {}) => admin.from('platform_audit').insert({ admin_id: user.id, owner_id: owner, action, details });

  const failure = (e: unknown) => { const m = e instanceof MailError ? e : new MailError('refused', e instanceof Error ? e.message : ''); console.error('email:', m.message, m.said.replace(/\S+@\S+/g, '(address)')); return m.reason; };

  const problem = (e: unknown) => ({ error: failure(e), said: e instanceof MailError ? e.said : '' });       // the mail server's own words, for the Super Admin only

  // An invitation by email, in the customer's language. When it cannot be sent, or on request, a link and a code to pass on by hand.
  const invite = async (email: string, name: string, language: string | null, byHand: boolean) => {
    const made = await admin.auth.admin.generateLink({ type: 'invite', email, options: { data: { name, invited: true, must_change_password: true } } });
    if (made.error || !made.data.user) { console.error('invitation failed:', made.error?.message); return null; }
    const id = made.data.user.id;
    if (language) {
      const { error } = await admin.from('tenant_accounts').update({ status: 'active', setup_done: false, language }).eq('owner_id', id);
      if (error) { console.error('account not active:', error.message); return null; }
    }
    const p = await person(admin, id), link = p ? await newLink(admin, id, 'invite', p.language) : null;
    if (!p || !link) return null;
    let reason: string | undefined, said: string | undefined;
    if (!byHand) try { await sendOne(await mailConfig(admin), p.email, inviteMail(p, link)); return { id, emailed: true }; } catch (e) { ({ error: reason, said } = problem(e)); }
    return { id, emailed: false, code: made.data.properties.email_otp, link, reason, said };
  };

  if (body.action === 'create_tenant') {
    const email = String(body.email ?? '').trim().toLowerCase(), name = String(body.name ?? '').trim(), language = String(body.language ?? 'sq');
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200 || !name || name.length > 80 || languageOf(language) !== language) return json({ error: 'invalid name or email' }, 400);
    const { data: list } = await admin.rpc('user_id_by_email', { p_email: email });
    if (list) return json({ error: 'exists' }, 409);
    const result = await invite(email, name, language, false);
    if (!result) return json({ error: 'invitation failed' }, 503);
    await log(result.id, 'tenant.invited', { email, language, emailed: result.emailed });
    return json(result);
  }
  if (body.action === 'invite_again') {
    const { data: target } = await admin.auth.admin.getUserById(String(body.ownerId ?? ''));
    if (!target?.user?.email || target.user.app_metadata?.platform_role === 'super_admin') return json({ error: 'not a tenant' }, 404);
    if (target.user.email_confirmed_at) return json({ error: 'already accepted' }, 409);
    const result = await invite(target.user.email, String(target.user.user_metadata?.name ?? ''), null, body.byHand === true);
    if (!result) return json({ error: 'invitation failed' }, 503);
    await log(target.user.id, 'tenant.invited', { emailed: result.emailed });
    return json(result);
  }
  if (body.action === 'reset_password') {
    const id = String(body.ownerId ?? '');
    if (!UUID.test(id)) return json({ error: 'invalid tenant' }, 400);
    const { data: target } = await admin.auth.admin.getUserById(id);
    if (!target?.user || target.user.app_metadata?.platform_role === 'super_admin') return json({ error: 'not a tenant' }, 404);
    const { error } = await admin.auth.admin.updateUserById(id, { password, email_confirm: true, user_metadata: { ...target.user.user_metadata, must_change_password: true } });
    if (error) { console.error('reset failed', error.message); return json({ error: 'password could not be changed' }, 503); }
    const { error: endError } = await admin.rpc('end_user_sessions', { p_user: id });
    if (endError) console.error('sessions not ended', endError.message);
    await log(id, 'tenant.password_reset');
    return json({ password, signedOut: !endError });
  }
  if (body.action === 'email_password_link') {
    const id = String(body.ownerId ?? ''), { data: target } = await admin.auth.admin.getUserById(id);
    if (!target?.user?.email_confirmed_at || target.user.app_metadata?.platform_role === 'super_admin') return json({ error: 'not a tenant' }, 404);
    try {
      const config = await mailConfig(admin), p = await person(admin, id), link = p ? await newLink(admin, id, 'recovery', p.language) : null;
      if (!p || !link) return json({ error: 'refused' }, 503);
      await sendOne(config, p.email, resetMail(p, link));
    } catch (e) { return json(problem(e), 502); }
    await log(id, 'tenant.password_email');
    return json({ ok: true });
  }

  // Deletes a customer for good. The caller has to send the email address again, so a wrong id alone deletes nobody.
  if (body.action === 'delete_tenant') {
    const id = String(body.ownerId ?? '');
    if (!UUID.test(id)) return json({ error: 'invalid tenant' }, 400);
    const { data: target } = await admin.auth.admin.getUserById(id);
    if (!target?.user || target.user.app_metadata?.platform_role === 'super_admin') return json({ error: 'not a tenant' }, 404);
    if (String(body.email ?? '').trim().toLowerCase() !== (target.user.email ?? '').toLowerCase()) return json({ error: 'email does not match' }, 409);
    // first nobody can add anything any more, then the files, then the account with everything in the database at once
    const { error: stopError } = await admin.from('tenant_accounts').update({ status: 'suspended' }).eq('owner_id', id);
    if (stopError) return json({ error: 'not deleted' }, 503);
    await admin.rpc('end_user_sessions', { p_user: id });
    try { for (const bucket of ['event-recordings', 'reference-images']) await emptyFolder(admin, bucket, id); }
    catch (e) { console.error('files not deleted:', e instanceof Error ? e.message : 'failed'); return json({ error: 'files not deleted' }, 503); }
    const { error } = await admin.rpc('delete_tenant', { p_owner: id, p_admin: user.id });
    if (error) { console.error('delete_tenant', error.message); return json({ error: 'not deleted' }, 503); }
    return json({ ok: true });
  }

  // Email settings and announcements. `text` in an answer is a reason the app explains.
  const me = async (language: string): Promise<Person> => ({ ...(await person(admin, user.id) ?? { name: 'Super Admin', email: user.email! }), language: languageOf(language) });
  if (body.action === 'test_email') {           // the invitation, so the sender and the design are checked together; its link does nothing
    try { const p = await me(String(body.language ?? 'sq')); await sendOne(await mailConfig(admin), p.email, inviteMail(p, `${url}/functions/v1/open`)); return json({ ok: true, to: p.email }); }
    catch (e) { return json(problem(e), 502); }
  }
  if (body.action === 'preview_announcement' || body.action === 'test_announcement') {
    const a = body.content as Announcement, language = String(body.language ?? 'sq');
    if (!a?.texts?.[a.main]?.title || !a.texts[a.main].body) return json({ error: 'invalid announcement' }, 400);
    const p = await me(language);
    if (body.action === 'preview_announcement') { const { data } = await admin.rpc('mail_config'); const m = announcementMail(p, a, data?.from_email ?? ''); return json({ subject: m.subject, html: m.html.replace(`cid:${ICON_CID}`, `data:image/png;base64,${ICON_PNG}`) }); }
    try { const c = await mailConfig(admin); await sendOne(c, p.email, announcementMail(p, a, c.from_email)); return json({ ok: true, to: p.email }); }
    catch (e) { return json(problem(e), 502); }
  }
  if (body.action === 'send_announcement') {    // a few recipients per call; the app calls again until nothing is left
    const id = String(body.id ?? '');
    if (!UUID.test(id)) return json({ error: 'invalid announcement' }, 400);
    let box: ReturnType<typeof mailer> | undefined;
    try {
      const c = await mailConfig(admin); box = mailer(c);
      await box.check();                         // a wrong password must not mark every customer as failed
      const { data, error } = await admin.rpc('announcement_claim', { p_id: id, p_limit: 5 });
      if (error) throw new MailError('refused', error.message);
      for (const p of (data.people ?? []) as (Person & { id: string })[]) {
        let reason: string | null = null;
        try { await box.send(p.email, announcementMail(p, data.content, c.from_email, new Date(data.created_at))); } catch (e) { reason = failure(e); }
        const { error: markError } = await admin.rpc('announcement_mark', { p_id: id, p_owner: p.id, p_error: reason });
        if (markError) console.error('announcement_mark', markError.message);
      }
      const { data: left } = await admin.rpc('announcement_left', { p_id: id });
      return json({ left: left ?? 0 });
    } catch (e) { return json(problem(e), 502); } finally { box?.close(); }
  }
  return json({ error: 'unknown action' }, 400);
});
