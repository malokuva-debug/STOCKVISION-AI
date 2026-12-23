// Encryption of the server functions against the web version, and the PDF reports. Run by .github/workflows/backend-tests.yml.
// With MAKE_VECTORS=1 it writes ios/Checks/vectors.json, which the build of the iPhone app opens with its own code.
import { seal } from '../functions/_shared/seal.ts';
import { adminPdf, type AdminReport, ownerPdf, type OwnerReport } from '../functions/_shared/reports.ts';
// deno-lint-ignore no-explicit-any
const web: any = await import(new URL('../../../web/js/vault.js', import.meta.url).href);
const ok = (cond: unknown, msg: string) => { if (!cond) throw new Error(msg); };
const file = new URL('../../../ios/Checks/vectors.json', import.meta.url);

Deno.test('the owner reads what the server and the web version encrypted, nobody else does', async () => {
  const k = await web.newKeys(), other = await web.newKeys(), text = 'Besa Çela – Šaban 👩‍🍳';
  for (const s of [await seal(k.pub, text), await web.seal(k.pub, text)]) {
    ok(/^enc1:[A-Za-z0-9+/]{120,}={0,2}$/.test(s) && await web.unseal(k.pub, k.secret, s) === text, 'opens');
    ok(await web.unseal(other.pub, other.secret, s).then(() => false, () => true), 'not with another key');
    const broken = s.slice(0, -6) + (s.at(-6) === 'A' ? 'B' : 'A') + s.slice(-5); ok(await web.unseal(k.pub, k.secret, broken).then(() => false, () => true), 'a changed text is noticed');
  }
  ok(await seal(k.pub, 'x') !== await seal(k.pub, 'x'), 'the same name never looks the same');
  ok((await seal(k.pub, 'ë'.repeat(80))).length <= 700 && (await seal(k.pub, '漢'.repeat(100))).length <= 800 && (await seal(k.pub, '漢'.repeat(2000))).length <= 12000, 'fits into the columns of migration 0025');
  const locked = await web.lock(k.secret, 'fjalëkalim'); ok(/^pw1:[A-Za-z0-9+/=]{80,160}$/.test(locked) && await web.unlock(locked, 'fjalëkalim') === k.secret && await web.unlock(locked, 'fjalekalim') === null, 'locked with the password');
  if (Deno.env.get('MAKE_VECTORS')) Deno.writeTextFileSync(file, JSON.stringify({ pub: k.pub, secret: k.secret, password: 'fjalëkalim', text, sealed: await web.seal(k.pub, text), locked, note: 'Made for the test, protects nothing.' }, null, 2) + '\n');
  const v = JSON.parse(Deno.readTextFileSync(file)); ok(await web.unseal(v.pub, v.secret, v.sealed) === v.text && await web.unlock(v.locked, v.password) === v.secret, 'the fixed values for the app');
});

const owner = (n: number): OwnerReport => ({ from: '2026-01-01', to: '2026-01-31', business: 'Café "Ä" (1) \\', currency: 'EUR', venue: null, total: n * 10, sales: n, items: n, unpriced: 0, previous: 0, days: Array.from({ length: Math.max(n, 1) }, (_, i) => ({ day: new Date(Date.UTC(2026, 0, 1 + i)).toISOString().slice(0, 10), total: 10, sales: 1 })), hours: [], venues: [], products: Array.from({ length: n }, (_, i) => ({ name: '漢字 ' + i, items: 1, total: 10 })) });
Deno.test('reports are complete PDF files, in both languages, also when empty or long', async () => {
  const admin: AdminReport = { from: '2026-01-01', to: '2026-01-31', currency: 'EUR', received: 0, payments_count: 0, previous: 0, waived: 0, gifts: 0, open: 0, overdue: 0, monthly: 0, active_venues: 0, months: [{ month: '2026-01', received: 0, payments: 0 }], tenants: [], payments: [], to_collect: [] };
  for (const l of ['sq', 'en'] as const) for (const pdf of [await ownerPdf(owner(0), l, 'x'), await ownerPdf(owner(366), l, 'x'), await adminPdf(admin, l, 'x', 'Europe/Belgrade')]) {
    const text = new TextDecoder('latin1').decode(pdf), at = Number(/startxref\n(\d+)/.exec(text)?.[1]);
    ok(text.startsWith('%PDF-1.7') && text.trimEnd().endsWith('%%EOF') && text.slice(at, at + 4) === 'xref', 'structure');
    for (const [i, line] of text.slice(at).split('\n').slice(3).entries()) { if (!/^\d{10} 00000 n/.test(line)) break; ok(text.slice(Number(line.slice(0, 10))).startsWith(`${i + 1} 0 obj`), 'object ' + (i + 1)); }
  }
});

Deno.test('an invitation works only with its email, and guessing is stopped', async () => {
  const w = await import('../functions/_shared/worker.ts'), pepper = 'p'.repeat(32), must = (c: unknown, m: string) => { if (!c) throw new Error(m); };
  for (let i = 0; i < 300; i++) must(/^[A-HJ-NP-Z][2-9A-HJ-NP-Z]{3}-[2-9A-HJ-NP-Z]{4}$/.test(w.workerCode()), 'code');
  must(w.cleanEmail(' Ben@X.al ') === 'ben@x.al' && w.cleanEmail('ben') === null && w.cleanEmail(5) === null, 'email');
  must(await w.codeHash(pepper, 'ben@x.al', 'k7qm 4tx9') === await w.codeHash(pepper, 'ben@x.al', 'K7QM-4TX9'), 'typed differently');
  must(await w.codeHash(pepper, 'ben@x.al', 'K7QM-4TX9') !== await w.codeHash(pepper, 'eve@x.al', 'K7QM-4TX9'), 'another email');
  const now = Date.now(), row = (who: string, client_key: string, i: number, success = false) => ({ who, client_key, success, attempted_at: new Date(now - i * 1000).toISOString() }), many = (n: number, f: (i: number) => ReturnType<typeof row>) => Array.from({ length: n }, (_, i) => f(i + 1));
  must(w.waitSeconds(many(4, (i) => row('a', '1', i)), 'a', '1', now) === 0 && w.waitSeconds(many(5, (i) => row('a', '1', i)), 'a', '1', now) > 0, 'five from one place');
  must(w.waitSeconds(many(5, (i) => row('a', '1', i)), 'a', '2', now) === 0 && w.waitSeconds(many(20, (i) => row('a', 'x' + i, i)), 'a', '2', now) > 0, 'twenty from many places');
  must(w.waitSeconds(many(60, (i) => row('m' + i, '1', i)), 'a', '1', now) > 0 && w.waitSeconds(many(60, (i) => row('m' + i, '1', i)), 'a', '2', now) === 0, 'many emails from one place');
  must(w.waitSeconds([row('a', '1', 0, true), ...many(9, (i) => row('a', '1', i))], 'a', '1', now) === 0, 'a right one starts again');
});
