// Web Push: a message for one device, readable only there (RFC 8291, aes128gcm), signed with our key (VAPID, RFC 8292). No library, only WebCrypto.
export interface Device { id: string; endpoint: string; p256dh: string; auth: string; language: string }
export interface Job { id: string; kind: 'activity' | 'camera' | 'test'; activity?: string; classification?: string; what?: string; title?: string; product?: string; camera?: string; venue?: string; devices: Device[] }
export interface Keys { public: string; jwk: JsonWebKey }
type Bytes = Uint8Array<ArrayBuffer>;
const utf8 = (s: string) => new TextEncoder().encode(s) as Bytes;
export const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
export const unb64 = (s: string) => Uint8Array.from(atob(s.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0)) as Bytes;
const join = (...p: Uint8Array[]) => { const o = new Uint8Array(p.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of p) { o.set(x, i); i += x.length; } return o as Bytes; };
const P256 = { name: 'ECDH', namedCurve: 'P-256' };
async function derive(salt: Bytes, secret: Bytes, info: Bytes, bytes: number) {
  const key = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, key, bytes * 8)) as Bytes;
}

export async function encrypt(text: string, device: Pick<Device, 'p256dh' | 'auth'>): Promise<Bytes> {
  const theirs = unb64(device.p256dh), once = await crypto.subtle.generateKey(P256, true, ['deriveBits']) as CryptoKeyPair, ours = new Uint8Array(await crypto.subtle.exportKey('raw', once.publicKey)) as Bytes, salt = crypto.getRandomValues(new Uint8Array(16)) as Bytes;
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: await crypto.subtle.importKey('raw', theirs, P256, false, []) }, once.privateKey, 256)) as Bytes;
  const secret = await derive(unb64(device.auth), shared, join(utf8('WebPush: info\0'), theirs, ours), 32);
  const key = await crypto.subtle.importKey('raw', await derive(salt, secret, utf8('Content-Encoding: aes128gcm\0'), 16), 'AES-GCM', false, ['encrypt']), iv = await derive(salt, secret, utf8('Content-Encoding: nonce\0'), 12);
  const sealed = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, join(utf8(text), new Uint8Array([2]))));
  return join(salt, new Uint8Array([0, 0, 16, 0, 65]), ours, sealed);
}

export async function signature(endpoint: string, keys: Keys, contact: string): Promise<string> {
  const part = (x: unknown) => b64(utf8(JSON.stringify(x))), body = part({ typ: 'JWT', alg: 'ES256' }) + '.' + part({ aud: new URL(endpoint).origin, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: contact });
  const key = await crypto.subtle.importKey('jwk', keys.jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  return `vapid t=${body}.${b64(new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, utf8(body))))}, k=${keys.public}`;
}

const TEXTS: Record<string, [string, string]> = {          // Albanian, English: the same words as in the app
  confirmed_sale: ['Shitje e konfirmuar', 'Confirmed Sale'], action_required: ['Kërkohet veprim', 'Action Required'], needs_review: ['Zbulimi duhet shqyrtuar', 'Detection needs review'],
  suspicious: ['Aktivitet i dyshimtë — kërkon shqyrtim', 'Suspicious activity — requires review'], camera: ['Kamera jashtë linje', 'Camera offline'], test: ['Njoftimet funksionojnë edhe me aplikacionin e mbyllur.', 'Notifications work, also with the app closed.'],
};
export function message(j: Job, language: string): { title: string; body: string; tag: string; url: string } {
  const t = (k: string) => TEXTS[k][language === 'en' ? 1 : 0], line = (...x: (string | undefined | null)[]) => x.filter(Boolean).join(' · ').slice(0, 300);
  if (j.kind === 'test') return { title: 'Gastro Smart', body: t('test'), tag: 'test', url: './#/notifications' };
  if (j.kind === 'camera') return { title: t('camera'), body: line(j.camera, j.venue), tag: j.id, url: './#/camera' };
  const title = j.classification === 'confirmed_sale' || j.classification === 'action_required' ? t(j.classification) : j.what === 'needs_review' ? t('needs_review') : j.what === 'disappeared' || j.what === 'left_without_sale' ? t('suspicious') : (j.title || t('suspicious')).slice(0, 120);
  return { title, body: line(j.product, j.venue), tag: j.activity ?? j.id, url: './#/activity/' + j.activity };
}

/** Sends all messages to all their devices. `gone`: the person removed the app or took the permission back. */
export async function deliver(jobs: Job[], keys: Keys, contact: string, send: typeof fetch = fetch) {
  const done: string[] = [], reached = new Set<string>(), gone = new Set<string>();
  await Promise.all(jobs.map(async (j) => {
    const results = await Promise.all(j.devices.map(async (d) => {
      try {
        const r = await send(d.endpoint, { method: 'POST', redirect: 'manual', signal: AbortSignal.timeout(15000), body: await encrypt(JSON.stringify(message(j, d.language)), d),
          headers: { 'Content-Encoding': 'aes128gcm', 'Content-Type': 'application/octet-stream', TTL: '3600', Urgency: 'high', Authorization: await signature(d.endpoint, keys, contact) } });
        await r.body?.cancel();
        if (r.status === 404 || r.status === 410) { gone.add(d.id); return true; }
        if (r.ok) { reached.add(d.id); return true; }
        console.error('push refused', new URL(d.endpoint).host, r.status); return r.status < 500 && r.status !== 429;          // asking again would not change a plain no
      } catch (e) { console.error('push failed', e instanceof Error ? e.name : 'error'); return false; }
    }));
    // once somebody has it, it is not repeated: two of the same are worse than one missing on a second device
    if (results.every(Boolean) || j.devices.some((d) => reached.has(d.id))) done.push(j.id);
  }));
  return { done, reached: [...reached], gone: [...gone] };
}

// deno-lint-ignore no-explicit-any
export async function sendPush(db: any): Promise<void> {
  const raw = Deno.env.get('PUSH_KEYS'); if (!raw) return;
  const keys = JSON.parse(atob(raw)) as Keys, { data, error } = await db.rpc('push_claim'); if (error) throw new Error(error.message);
  const jobs = data as Job[]; if (!jobs.length) return;
  const run = async (list: Job[]) => { if (!list.length) return; const r = await deliver(list, keys, 'mailto:info@gastrosmart.com'), { error: e } = await db.rpc('push_done', { p_ids: r.done, p_reached: r.reached, p_gone: r.gone }); if (e) console.error('push_done', e.message); };
  // a test waits ten seconds, so that there is time to close the app
  await Promise.all([run(jobs.filter((j) => j.kind !== 'test')), (async () => { const tests = jobs.filter((j) => j.kind === 'test'); if (tests.length) { await new Promise((r) => setTimeout(r, 10000)); await run(tests); } })()]);
}
