// The Super Admin actions that need the auth server: invite a customer, and give a customer a new temporary password.
// Everything else the Super Admin does goes through database functions (migration 0016).
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function temporaryPassword(): string {       // 14 characters without look-alikes, about 80 bits
  const abc = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789', out: string[] = [];
  while (out.length < 14) for (const b of crypto.getRandomValues(new Uint8Array(32))) if (b < 256 - 256 % abc.length && out.length < 14) out.push(abc[b % abc.length]);
  return out.join('');
}
Deno.serve(async (req) => {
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

  // An invitation by email. When the email cannot be sent (no mail sender set up, limit reached), or on request, a link and a code to pass on by hand.
  const invite = async (email: string, name: string, byHand: boolean) => {
    const data = { name, invited: true, must_change_password: true };
    if (!byHand) {
      const sent = await admin.auth.admin.inviteUserByEmail(email, { data });
      if (!sent.error && sent.data.user) return { id: sent.data.user.id, emailed: true };
      console.error('invitation email not sent:', sent.error?.code, sent.error?.message);
      if (sent.error?.code === 'email_exists') return null;
    }
    const made = await admin.auth.admin.generateLink({ type: 'invite', email, options: { data } });
    if (made.error || !made.data.user) { console.error('invitation link failed:', made.error?.message); return null; }
    return { id: made.data.user.id, emailed: false, code: made.data.properties.email_otp, link: `${url}/functions/v1/open?t=${made.data.properties.hashed_token}&k=invite` };
  };

  if (body.action === 'create_tenant') {
    const email = String(body.email ?? '').trim().toLowerCase(), name = String(body.name ?? '').trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200 || !name || name.length > 80) return json({ error: 'invalid name or email' }, 400);
    const { data: list } = await admin.rpc('user_id_by_email', { p_email: email });
    if (list) return json({ error: 'exists' }, 409);
    const result = await invite(email, name, false);
    if (!result) return json({ error: 'invitation failed' }, 503);
    const { error } = await admin.from('tenant_accounts').update({ status: 'active', setup_done: false }).eq('owner_id', result.id);
    if (error) return json({ error: 'account created but not active' }, 503);
    await log(result.id, 'tenant.invited', { email, emailed: result.emailed });
    return json(result);
  }
  if (body.action === 'invite_again') {
    const { data: target } = await admin.auth.admin.getUserById(String(body.ownerId ?? ''));
    if (!target?.user?.email || target.user.app_metadata?.platform_role === 'super_admin') return json({ error: 'not a tenant' }, 404);
    if (target.user.email_confirmed_at) return json({ error: 'already accepted' }, 409);
    const result = await invite(target.user.email, String(target.user.user_metadata?.name ?? ''), body.byHand === true);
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
  return json({ error: 'unknown action' }, 400);
});
