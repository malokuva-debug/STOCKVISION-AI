// The two Super Admin actions that need the auth server: create a customer account, and give a customer a new temporary password.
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

  if (body.action === 'create_tenant') {
    const email = String(body.email ?? '').trim().toLowerCase(), name = String(body.name ?? '').trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200 || !name || name.length > 80) return json({ error: 'invalid name or email' }, 400);
    const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { name, must_change_password: true } });
    if (error || !data.user) { console.error('create tenant failed', error?.message); return json({ error: 'exists' }, 409); }
    const { error: accountError } = await admin.from('tenant_accounts').update({ status: 'active' }).eq('owner_id', data.user.id);
    if (accountError) return json({ error: 'account created but not active' }, 503);
    await log(data.user.id, 'tenant.created', { email });
    return json({ id: data.user.id, password });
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
