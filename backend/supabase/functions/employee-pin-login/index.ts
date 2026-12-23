// Employee sign-in with email and PIN. Checked server-side (hashed, rate limited, locked out after repeated failures),
// then mints a short-lived JWT that Postgres row level security understands.
//
// Required secrets: EMPLOYEE_JWT_SECRET (the legacy HS256 JWT secret of the project),
//                   PIN_PEPPER (random 32+ byte string, never leaves the server).
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { SignJWT } from 'https://esm.sh/jose@5.9.6';
import { pinLookup, verifyPin } from '../_shared/pin.ts';
import { attempt, cleanEmail, emailLookup } from '../_shared/worker.ts';

// Custom secrets may not start with SUPABASE_, so the project's legacy HS256 JWT secret is stored as EMPLOYEE_JWT_SECRET.
const jwtSecret = Deno.env.get('EMPLOYEE_JWT_SECRET') ?? '';
const SESSION_SECONDS = 8 * 3600;
const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  if (jwtSecret.length < 32 || !Deno.env.get('PIN_PEPPER')) return json({ error: 'worker sign-in is not configured' }, 503);
  let body: { email?: string; locationId?: string; pin?: string };
  try { body = await req.json(); } catch { return json({ error: 'invalid json' }, 400); }
  const { locationId, pin } = body, email = cleanEmail(body.email);
  if (!email || (locationId !== undefined && !UUID.test(locationId)) || typeof pin !== 'string' || !/^\d{4,8}$/.test(pin)) return json({ error: 'invalid credentials' }, 400);
  const pepper = Deno.env.get('PIN_PEPPER')!, db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const lookup = await emailLookup(pepper, email), tried = await attempt(db, req, lookup);
  if (tried.wait > 0) return json({ error: 'too many attempts', retryAfterSeconds: tried.wait }, 429, { 'retry-after': String(tried.wait) });

  // One person may work at several venues, also of different owners. The keyed lookup finds those with this PIN, the salted hash confirms it once.
  const { data: people, error: peopleError } = await db.from('employees').select('id, display_name, role, extra_permissions, pin_hash, pin_lookup, location_id').eq('email_lookup', lookup).eq('is_active', true).limit(50);
  if (peopleError) return json({ error: 'temporarily unavailable' }, 503);
  const mine = []; for (const p of people ?? []) if (p.pin_hash && p.pin_lookup === await pinLookup(pepper, p.location_id, `${email}:${pin}`)) mine.push(p);
  // an unknown email takes as long as a wrong PIN
  const right = await verifyPin(pin, mine[0]?.pin_hash ?? 'pbkdf2-sha256$600000$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=');
  if (!mine.length || !right) return json({ error: 'invalid credentials' }, 401);
  await tried.ok();

  const { data: places } = await db.from('locations').select('id, owner_id, name, employee_permissions').in('id', mine.map((p) => p.location_id)).eq('is_active', true).order('name');
  const open = []; for (const l of places ?? []) if ((await db.rpc('venue_allows', { p_location: l.id, p_service: 'workers' })).data === true) open.push(l);
  if (!open.length) return json({ error: 'worker sign-in is switched off for this venue' }, 403);
  if (!locationId && open.length > 1) return json({ venues: open.map((l) => ({ id: l.id, name: l.name })) });      // the app asks which one
  const loc = locationId ? open.find((l) => l.id === locationId) : open[0], employee = mine.find((p) => p.location_id === loc?.id);
  if (!loc || !employee) return json({ error: 'invalid credentials' }, 401);

  // Personal permissions are a ceiling, never an additive grant: only what the owner allows for the whole venue as well.
  const venueAllowed = new Set<string>(loc.employee_permissions ?? []), permissions = [...new Set<string>(employee.extra_permissions ?? [])].filter((p) => venueAllowed.has(p));
  const sessionId = crypto.randomUUID();
  const expiresAt = new Date(Date.now() + SESSION_SECONDS * 1000).toISOString();
  const { error: sessionError } = await db.from('employee_sessions').insert({ id: sessionId, employee_id: employee.id, owner_id: loc.owner_id, location_id: loc.id, expires_at: expiresAt });
  if (sessionError) return json({ error: 'temporarily unavailable' }, 503);

  const token = await new SignJWT({
    role: 'authenticated', aud: 'authenticated', app_role: 'employee', session_id: sessionId,
    owner_id: loc.owner_id, location_id: loc.id, employee_id: employee.id, permissions,
  }).setProtectedHeader({ alg: 'HS256' })
    .setSubject(employee.id)
    .setIssuedAt().setExpirationTime(`${SESSION_SECONDS}s`)
    .sign(new TextEncoder().encode(jwtSecret));

  await db.from('audit_log').insert({
    owner_id: loc.owner_id, location_id: loc.id, actor_type: 'employee', actor_id: employee.id,
    action: 'employee.login',
  });
  // an encrypted name can only be read by the owner; the app shows the email instead
  return json({ token, expiresInSeconds: SESSION_SECONDS, location: { id: loc.id, name: loc.name }, permissions,
                employee: { id: employee.id, name: employee.display_name.startsWith('enc1:') ? null : employee.display_name, role: employee.role } });
});
