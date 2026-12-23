// An employee is found by email. The address itself is stored encrypted for the owner; what is compared here are keyed hashes,
// which without PIN_PEPPER say nothing.
import { hex, normalizeCode } from './join.ts';
import { clientPolicy, locationPolicy, type LockPolicy, lockoutState } from './pin.ts';

export const cleanEmail = (v: unknown): string | null => { const e = typeof v === 'string' ? v.trim().toLowerCase() : ''; return e.length <= 200 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e) ? e : null; };
async function keyed(pepper: string, text: string): Promise<string> {
  const e = new TextEncoder(), key = await crypto.subtle.importKey('raw', e.encode(pepper), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(new Uint8Array(await crypto.subtle.sign('HMAC', key, e.encode(text))));
}
export const emailLookup = (pepper: string, email: string) => keyed(pepper, `email|${email}`);
/** The code is worth nothing without the email it was made for. */
export const codeHash = (pepper: string, email: string, code: string) => keyed(pepper, `code|${email}|${normalizeCode(code)}`);

/** 8 characters to read out or type, like K7QM-4TX9. Starts with a letter, so the app can tell it from the digits a business owner gets. */
export function workerCode(): string {
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ', all = '23456789' + letters, pick = (abc: string) => { for (;;) { const b = crypto.getRandomValues(new Uint8Array(1))[0]; if (b < 256 - 256 % abc.length) return abc[b % abc.length]; } };
  const c = pick(letters) + Array.from({ length: 7 }, () => pick(all)).join('');
  return `${c.slice(0, 4)}-${c.slice(4)}`;
}

/** Everything from one network, whatever the email: nobody tries one PIN with many addresses. */
export const networkPolicy: LockPolicy = { windowMs: 24 * 3600_000, steps: [{ failures: 60, lockMs: 3_600_000 }, { failures: 150, lockMs: 86_400_000 }] };
export interface Tried { who: string; client_key: string; success: boolean; attempted_at: string }
export function waitSeconds(rows: Tried[], who: string, client: string, now: number): number {
  const at = (l: Tried[]) => l.map((r) => ({ atMs: Date.parse(r.attempted_at), success: r.success })), same = rows.filter((r) => r.who === who);
  const locks = [lockoutState(at(same.filter((r) => r.client_key === client)), now, clientPolicy), lockoutState(at(same), now, locationPolicy), lockoutState(at(rows.filter((r) => r.client_key === client && !r.success)), now, networkPolicy)];
  return Math.ceil(Math.max(...locks.map((l) => l.locked ? l.retryAfterMs : 0)) / 1000);
}
/** Counts this attempt before it is checked, so that many at the same moment do not slip through. `wait` > 0: too many. */
// deno-lint-ignore no-explicit-any
export async function attempt(db: any, req: Request, who: string): Promise<{ wait: number; ok: () => Promise<void> }> {
  const client = (req.headers.get('x-forwarded-for')?.split(',')[0].trim() || 'unknown').slice(0, 64), since = new Date(Date.now() - 24 * 3600_000).toISOString();
  const { data: mine, error } = await db.from('worker_sign_ins').insert({ who, client_key: client, success: false }).select('id').single();
  if (error) throw new Error('attempt not counted');
  const list = (column: string, value: string) => db.from('worker_sign_ins').select('id, who, client_key, success, attempted_at').eq(column, value).neq('id', mine.id).gte('attempted_at', since).order('attempted_at', { ascending: false }).limit(500);
  const [a, b] = await Promise.all([list('who', who), list('client_key', client)]);
  if (a.error || b.error) throw new Error('attempts not read');
  const rows = [...new Map([...a.data, ...b.data].map((r: Tried & { id: number }) => [r.id, r])).values()] as Tried[], wait = waitSeconds(rows, who, client, Date.now());
  if (wait > 0) await db.from('worker_sign_ins').delete().eq('id', mine.id);       // a refused attempt does not make the wait longer
  return { wait, ok: async () => { await db.from('worker_sign_ins').update({ success: true }).eq('id', mine.id); } };
}
