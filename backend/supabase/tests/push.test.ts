// What the phone does with a message: opens it with its own key and checks who signed it.
import { b64, deliver, encrypt, type Job, message, signature, unb64 } from '../functions/_shared/push.ts';
const ok = (x: unknown, m: string) => { if (!x) throw new Error(m); };
const raw = async (k: CryptoKey) => new Uint8Array(await crypto.subtle.exportKey('raw', k)) as Uint8Array<ArrayBuffer>, enc = (s: string) => new TextEncoder().encode(s) as Uint8Array<ArrayBuffer>;
const phone = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']) as CryptoKeyPair, auth = crypto.getRandomValues(new Uint8Array(16)), p256dh = b64(await raw(phone.publicKey));
const own = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']) as CryptoKeyPair, keys = { public: b64(await raw(own.publicKey)), jwk: await crypto.subtle.exportKey('jwk', own.privateKey) };
const device = (id: string, n: number, language = 'sq') => ({ id, endpoint: `https://web.push.apple.com/${n}`, p256dh, auth: b64(auth), language });
async function open(b: Uint8Array<ArrayBuffer>, me = { key: phone.privateKey, pub: p256dh, auth: auth as Uint8Array<ArrayBuffer> }) {
  const salt = b.slice(0, 16), theirs = b.slice(21, 86), hk = async (s: Uint8Array<ArrayBuffer>, k: Uint8Array<ArrayBuffer>, i: Uint8Array<ArrayBuffer>, n: number) => new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt: s, info: i }, await crypto.subtle.importKey('raw', k, 'HKDF', false, ['deriveBits']), n * 8));
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: await crypto.subtle.importKey('raw', theirs, { name: 'ECDH', namedCurve: 'P-256' }, false, []) }, me.key, 256));
  const ikm = await hk(me.auth, shared, new Uint8Array([...enc('WebPush: info\0'), ...unb64(me.pub), ...theirs]), 32), key = await crypto.subtle.importKey('raw', await hk(salt, ikm, enc('Content-Encoding: aes128gcm\0'), 16), 'AES-GCM', false, ['decrypt']);
  const plain = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: await hk(salt, ikm, enc('Content-Encoding: nonce\0'), 12) }, key, b.slice(86))); ok(plain.at(-1) === 2, 'last record'); return new TextDecoder().decode(plain.slice(0, -1));
}
const test = (globalThis as unknown as { Deno?: { test: (n: string, f: () => Promise<void>) => void } }).Deno?.test ?? ((n: string, f: () => Promise<void>) => f().then(() => console.log('ok', n)));
test('the phone can read it, and nobody can change it', async () => {
  const b = await encrypt('Kërkohet veprim ☕', { p256dh, auth: b64(auth) }); ok(await open(b) === 'Kërkohet veprim ☕', 'text'); b[90] ^= 1; ok(await open(b).then(() => false, () => true), 'changed');
});
test('signed for the service it goes to', async () => {
  const s = await signature('https://web.push.apple.com/x', keys, 'mailto:a@b.c'), [, h, p, sig] = /^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=/.exec(s)!; ok(s.endsWith(keys.public), 'key');
  ok(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, own.publicKey, unb64(sig), enc(`${h}.${p}`)), 'signature'); const c = JSON.parse(new TextDecoder().decode(unb64(p))); ok(c.aud === 'https://web.push.apple.com' && c.exp > Date.now() / 1000 && c.exp < Date.now() / 1000 + 86400, 'claims');
});
test('who got it, who is gone, what is tried again', async () => {
  const job = (id: string, ...d: number[]): Job => ({ id, kind: 'activity', activity: id, classification: 'suspicious', what: 'disappeared', product: 'Cola', venue: 'Cafe', devices: d.map((n) => device('d' + n, n)) }), seen: string[] = [];
  const send = (async (u: string, o: { body: Uint8Array<ArrayBuffer> }) => { seen.push(await open(o.body)); const n = +u.split('/').pop()!; if (n === 9) throw new Error('net'); return new Response(null, { status: n }); }) as unknown as typeof fetch;
  const r = await deliver([job('a', 201), job('b', 410), job('c', 503), job('d', 201, 503), job('e', 400), job('f', 9), job('g')], keys, 'mailto:a@b.c', send);
  ok(r.done.sort().join() === 'a,b,d,e,g' && r.reached.join() === 'd201' && r.gone.join() === 'd410', JSON.stringify(r)); ok(JSON.parse(seen[0]).body === 'Cola · Cafe' && JSON.parse(seen[0]).title.startsWith('Aktivitet'), seen[0]);
});
test('words', async () => {
  const j: Job = { id: 'x', kind: 'activity', activity: 'x', classification: 'suspicious', what: 'other', title: 'TEST', venue: 'V', devices: [] }; ok(message(j, 'en').title === 'TEST' && message(j, 'en').url === './#/activity/x', 'server title');
  ok(message({ id: 'c', kind: 'camera', camera: 'Bar', venue: 'V', devices: [] }, 'en').title === 'Camera offline', 'camera'); await Promise.resolve();
});
test('this test reads the example of the standard (RFC 8291, 5)', async () => {
  const pub = 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4', xy = unb64(pub), key = await crypto.subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', d: 'q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94', x: b64(xy.slice(1, 33)), y: b64(xy.slice(33)) }, { name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
  ok(await open(unb64('DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN'), { key, pub, auth: unb64('BTBZMqHH6r4Tts7J_aSIgg') }) === 'When I grow up, I want to be a watermelon', 'example');
});
