// Employee PIN login. Verifies a PIN server-side (hashed, rate limited, locked out after repeated failures),
// then mints a short-lived JWT that Postgres row level security understands.
//
// Required secrets: EMPLOYEE_JWT_SECRET (the legacy HS256 JWT secret of the project),
//                   PIN_PEPPER (random 32+ byte string, never leaves the server).
import { serve } from '../_shared/web.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';
import { SignJWT } from 'https://esm.sh/jose@5.9.6';
import { verifyPin, pinLookup, lockoutState, clientPolicy, locationPolicy, validatePinFormat } from '../_shared/pin.ts';

// Custom secrets may not start with SUPABASE_, so the project's legacy HS256 JWT secret is stored as EMPLOYEE_JWT_SECRET.
const jwtSecret = Deno.env.get('EMPLOYEE_JWT_SECRET') ?? '';
const SESSION_SECONDS = 8 * 3600;
const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  if (jwtSecret.length < 32 || !Deno.env.get('PIN_PEPPER')) return json({ error: 'worker sign-in is not configured' }, 503);
  let body: { locationId?: string; pin?: string; deviceId?: string };
  try { body = await req.json(); } catch { return json({ error: 'invalid json' }, 400); }
  const { locationId, pin } = body;
  if (!locationId || !UUID.test(locationId) || typeof pin !== 'string' || validatePinFormat(pin) !== null) {
    return json({ error: 'invalid credentials' }, 400);
  }
  // identify the caller: device id (random per install) plus network address
  const ip = req.headers.get('x-forwarded-for')?.split(',')[0].trim() ?? 'unknown';
  const clientKey = `${(body.deviceId ?? 'nodevice').slice(0, 64)}|${ip}`;

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const now = Date.now();
  const since = new Date(now - 24 * 3600_000).toISOString();

  const { data: rows, error: attemptsError } = await db.from('pin_attempts')
    .select('client_key, success, attempted_at').eq('location_id', locationId).gte('attempted_at', since)
    .order('attempted_at', { ascending: false }).limit(500);
  if (attemptsError) return json({ error: 'temporarily unavailable' }, 503);
  const all = (rows ?? []).map(r => ({ key: r.client_key as string, atMs: Date.parse(r.attempted_at as string), success: r.success as boolean }));
  const mine = lockoutState(all.filter(a => a.key === clientKey), now, clientPolicy);
  const site = lockoutState(all, now, locationPolicy);
  if (mine.locked || site.locked) {
    const wait = Math.ceil(Math.max(mine.retryAfterMs, site.retryAfterMs) / 1000);
    return json({ error: 'too many attempts', retryAfterSeconds: wait }, 429, { 'retry-after': String(wait) });
  }

  const { data: loc } = await db.from('locations').select('id, owner_id, name, is_active, employee_permissions').eq('id', locationId).maybeSingle();

  if (loc) {
    const { data: allowed } = await db.rpc('venue_allows', { p_location: loc.id, p_service: 'workers' });
    if (allowed !== true) return json({ error: 'worker sign-in is switched off for this venue' }, 403);
  }

  let ok = false;
  let employee: { id: string; display_name: string; role: string; extra_permissions: string[] } | null = null;
  if (loc && loc.is_active) {
    // 1) personal PIN: found through the keyed lookup, then verified against the salted hash
    const lookup = await pinLookup(Deno.env.get('PIN_PEPPER')!, locationId, pin);
    const { data: emp } = await db.from('employees')
      .select('id, display_name, role, extra_permissions, pin_hash').eq('location_id', locationId).eq('pin_lookup', lookup).eq('is_active', true).maybeSingle();
    if (emp?.pin_hash && await verifyPin(pin, emp.pin_hash)) { ok = true; employee = emp; }
    // 2) otherwise the shared location PIN
    if (!ok) {
      const { data: lp } = await db.from('location_pins').select('pin_hash').eq('location_id', locationId).maybeSingle();
      if (lp?.pin_hash && await verifyPin(pin, lp.pin_hash)) ok = true;
    }
  } else {
    // keep the timing of a wrong PIN so inactive/unknown locations are indistinguishable
    await verifyPin(pin, 'pbkdf2-sha256$600000$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=');
  }

  await db.from('pin_attempts').insert({ location_id: locationId, client_key: clientKey, success: ok });
  if (!ok || !loc) {
    if (loc) await db.from('audit_log').insert({ owner_id: loc.owner_id, location_id: locationId, actor_type: 'system', action: 'employee.login_failed', details: { client: clientKey } });
    return json({ error: 'invalid credentials' }, 401);
  }

  // Personal permissions are a ceiling, never an additive grant. The owner controls the
  // venue-wide allow-list; an employee receives only the intersection. Shared venue PIN
  // sessions continue to receive the venue allow-list.
  const venueAllowed = new Set<string>(loc.employee_permissions ?? []);
  const permissions = employee
    ? [...new Set(employee.extra_permissions ?? [])].filter(p => venueAllowed.has(p))
    : [...venueAllowed].filter(p => !p.startsWith('activities.'));   // reviews need a person behind them, not a shared PIN
  const sessionId = crypto.randomUUID();
  const expiresAt = new Date(Date.now() + SESSION_SECONDS * 1000).toISOString();
  const { error: sessionError } = await db.from('employee_sessions').insert({ id: sessionId, employee_id: employee?.id ?? null, owner_id: loc.owner_id, location_id: loc.id, expires_at: expiresAt });
  if (sessionError) return json({ error: 'temporarily unavailable' }, 503);

  const token = await new SignJWT({
    role: 'authenticated', aud: 'authenticated', app_role: 'employee', session_id: sessionId,
    owner_id: loc.owner_id, location_id: loc.id, employee_id: employee?.id ?? null, permissions,
  }).setProtectedHeader({ alg: 'HS256' })
    .setSubject(employee?.id ?? `location:${loc.id}`)
    .setIssuedAt().setExpirationTime(`${SESSION_SECONDS}s`)
    .sign(new TextEncoder().encode(jwtSecret));

  await db.from('audit_log').insert({
    owner_id: loc.owner_id, location_id: loc.id, actor_type: 'employee', actor_id: employee?.id ?? null,
    action: 'employee.login', details: { personal_pin: employee !== null },
  });
  // an encrypted name can only be read by the owner; the employee's own device remembers it
  return json({ token, expiresInSeconds: SESSION_SECONDS, location: { id: loc.id, name: loc.name }, permissions,
                employee: employee ? { id: employee.id, name: employee.display_name.startsWith('enc1:') ? null : employee.display_name, role: employee.role } : null });
});
