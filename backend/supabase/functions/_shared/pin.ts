// PIN handling shared by the Edge Functions and the Node tests. Uses only the Web Crypto API,
// which exists in both Deno (Supabase Edge Functions) and Node 20+.

const enc = new TextEncoder();
export const PBKDF2_ITERATIONS = 600_000; // OWASP guidance for PBKDF2-HMAC-SHA256

const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u));
const unb64 = (s: string) => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const hex = (u: Uint8Array) => [...u].map(b => b.toString(16).padStart(2, '0')).join('');

/** Returns an error message, or null when the PIN is acceptable. */
export function validatePinFormat(pin: string): string | null {
  if (!/^\d{4,8}$/.test(pin)) return 'PIN must be 4 to 8 digits';
  if (/^(\d)\1+$/.test(pin)) return 'PIN must not repeat one digit';
  const d = [...pin].map(Number);
  const step = d[1] - d[0];
  if (Math.abs(step) === 1 && d.every((v, i) => i === 0 || v - d[i - 1] === step)) return 'PIN must not be a simple sequence';
  return null;
}

export async function hashPin(pin: string, opts: { iterations?: number; salt?: Uint8Array } = {}): Promise<string> {
  const iterations = opts.iterations ?? PBKDF2_ITERATIONS;
  const salt = opts.salt ?? crypto.getRandomValues(new Uint8Array(16));
  const key = await crypto.subtle.importKey('raw', enc.encode(pin), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: salt as BufferSource, iterations }, key, 256);
  return `pbkdf2-sha256$${iterations}$${b64(salt)}$${b64(new Uint8Array(bits))}`;
}

export async function verifyPin(pin: string, stored: string): Promise<boolean> {
  const parts = stored.split('$');
  if (parts.length !== 4 || parts[0] !== 'pbkdf2-sha256') return false;
  const iterations = Number(parts[1]);
  if (!Number.isInteger(iterations) || iterations < 1) return false;
  const expected = unb64(parts[3]);
  const actual = unb64((await hashPin(pin, { iterations, salt: unb64(parts[2]) })).split('$')[3]);
  if (actual.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < actual.length; i++) diff |= actual[i] ^ expected[i]; // constant time
  return diff === 0;
}

/**
 * Keyed lookup value so the database can enforce "one employee PIN per location" with a unique index
 * even though the real hash is salted. The pepper lives only in the Edge Function secrets.
 */
export async function pinLookup(pepper: string, locationId: string, pin: string): Promise<string> {
  const key = await crypto.subtle.importKey('raw', enc.encode(pepper), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(`${locationId}:${pin}`))));
}

export interface Attempt { atMs: number; success: boolean }
export interface LockPolicy { steps: { failures: number; lockMs: number }[]; windowMs: number }

/** Per device: 5 failures lock for 1 min, 8 for 15 min, 10 for 1 h, 15 for 24 h. */
export const clientPolicy: LockPolicy = {
  windowMs: 24 * 3600_000,
  steps: [{ failures: 5, lockMs: 60_000 }, { failures: 8, lockMs: 900_000 }, { failures: 10, lockMs: 3_600_000 }, { failures: 15, lockMs: 86_400_000 }],
};
/** Across all devices of one location, so a 4-digit PIN cannot be brute-forced from many phones. */
export const locationPolicy: LockPolicy = {
  windowMs: 24 * 3600_000,
  steps: [{ failures: 20, lockMs: 900_000 }, { failures: 40, lockMs: 3_600_000 }, { failures: 60, lockMs: 86_400_000 }],
};

/** Failures since the last success inside the window decide the lockout. */
export function lockoutState(attempts: Attempt[], nowMs: number, policy: LockPolicy = clientPolicy): { locked: boolean; retryAfterMs: number } {
  const recent = attempts.filter(a => nowMs - a.atMs <= policy.windowMs).sort((a, b) => a.atMs - b.atMs);
  let lastSuccess = -Infinity;
  for (const a of recent) if (a.success) lastSuccess = a.atMs;
  const failures = recent.filter(a => !a.success && a.atMs > lastSuccess);
  let lockMs = 0;
  for (const s of policy.steps) if (failures.length >= s.failures) lockMs = s.lockMs;
  if (lockMs === 0) return { locked: false, retryAfterMs: 0 };
  const until = failures[failures.length - 1].atMs + lockMs;
  return until > nowMs ? { locked: true, retryAfterMs: until - nowMs } : { locked: false, retryAfterMs: 0 };
}
