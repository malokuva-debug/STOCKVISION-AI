// Personal data only the owner can read: employee names, internal notes, labels of join codes.
// The server stores 'enc1:…' texts and a private key that is locked with the owner's password and with a recovery code.
// Both are used only here, on this device; the server never gets the open key. Same formats as _shared/seal.ts and PrivateText.swift.
import { store } from './core.js';

const s = crypto.subtle, curve = { name: 'ECDH', namedCurve: 'P-256' }, utf8 = (t) => new TextEncoder().encode(t);
const raw = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)), b64 = (...parts) => btoa(Array.from(parts.flatMap((p) => [...new Uint8Array(p)]), (b) => String.fromCharCode(b)).join(''));
const url64 = (b) => b64(b).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

async function textKey(mine, theirs, salt, use) {
  const secret = await s.deriveBits({ name: 'ECDH', public: theirs }, mine, 256);
  return s.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt, info: utf8('gastrosmart-enc1') }, await s.importKey('raw', secret, 'HKDF', false, ['deriveKey']), { name: 'AES-GCM', length: 256 }, false, [use]);
}
const publicKey = (bytes) => s.importKey('raw', bytes, curve, false, []);
/** Anybody can do this with the public key, nobody can undo it without the private one. */
export async function seal(pub, text) {
  const to = raw(pub), once = await s.generateKey(curve, true, ['deriveBits']), mine = new Uint8Array(await s.exportKey('raw', once.publicKey)), iv = crypto.getRandomValues(new Uint8Array(12));
  return 'enc1:' + b64(mine, iv, await s.encrypt({ name: 'AES-GCM', iv }, await textKey(once.privateKey, await publicKey(to), new Uint8Array([...mine, ...to]), 'encrypt'), utf8(text)));
}
const privateKey = (pub, secret) => { const p = raw(pub); return s.importKey('jwk', { kty: 'EC', crv: 'P-256', x: url64(p.slice(1, 33)), y: url64(p.slice(33)), d: url64(raw(secret)) }, curve, false, ['deriveBits']); };
export async function unseal(pub, secret, text) {
  const b = raw(text.slice(5)), from = b.slice(0, 65);
  return new TextDecoder().decode(await s.decrypt({ name: 'AES-GCM', iv: b.slice(65, 77) }, await textKey(await privateKey(pub, secret), await publicKey(from), new Uint8Array([...from, ...raw(pub)]), 'decrypt'), b.slice(77)));
}
const lockKey = async (password, salt, use) => s.deriveKey({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: 600000 }, await s.importKey('raw', utf8(password.normalize('NFC')), 'PBKDF2', false, ['deriveKey']), { name: 'AES-GCM', length: 256 }, false, [use]);
export async function lock(secret, password) { const salt = crypto.getRandomValues(new Uint8Array(16)), iv = crypto.getRandomValues(new Uint8Array(12)); return 'pw1:' + b64(salt, iv, await s.encrypt({ name: 'AES-GCM', iv }, await lockKey(password, salt, 'encrypt'), raw(secret))); }
/** null when the password is not the right one. */
export async function unlock(locked, password) { const b = raw(locked.slice(4)); try { return b64(await s.decrypt({ name: 'AES-GCM', iv: b.slice(16, 28) }, await lockKey(password, b.slice(0, 16), 'decrypt'), b.slice(28))); } catch { return null; } }
export async function newKeys() { const k = await s.generateKey(curve, true, ['deriveBits']), j = await s.exportKey('jwk', k.privateKey); return { pub: b64(await s.exportKey('raw', k.publicKey)), secret: b64(raw(j.d.replace(/-/g, '+').replace(/_/g, '/'))) }; }
/** 24 characters without look-alikes: 120 bits. */
export function newCode() { const abc = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; return [...crypto.getRandomValues(new Uint8Array(24))].map((b) => abc[b % 32]).join('').replace(/(.{4})(?!$)/g, '$1-'); }
export const plainCode = (c) => c.toUpperCase().replace(/[^A-Z0-9]/g, '');

export const isSealed = (t) => typeof t === 'string' && t.startsWith('enc1:');
export const vault = {
  state: 'off',            // off: the server does not know this yet | none: no key yet | locked | open
  password: null,          // of the sign-in a moment ago; forgotten right after it was used
  code: null,              // a new recovery code that still has to be shown
  get key() { return store.get('vault'); },
  /** After signing in, after a new password, and when the page is opened again. */
  async ready(api) {
    const password = this.password; this.password = null; this.state = 'off';
    const { keys, readable } = await api.rpc('my_keys'), mine = this.key;
    if (!keys) { store.set('vault', null); this.state = 'none'; if (password) await this.create(api, password); return; }
    if (mine?.pub === keys.public_key) {
      this.state = 'open';
      if (password && !await unlock(keys.by_password, password)) await api.rpc('save_my_keys', { p_public: mine.pub, p_by_password: await lock(mine.secret, password) });       // the password was changed
    } else {
      this.state = 'locked'; const secret = password && await unlock(keys.by_password, password);
      if (secret) this.open(keys.public_key, secret); else return;
    }
    if (readable > 0) await this.sealOld(api);
  },
  open(pub, secret) { store.set('vault', { pub, secret }); this.state = 'open'; },
  async create(api, password, replace = false) {
    const k = await newKeys(), code = newCode();
    await api.rpc('save_my_keys', { p_public: k.pub, p_by_password: await lock(k.secret, password), p_by_recovery: await lock(k.secret, plainCode(code)), p_replace: replace });
    this.open(k.pub, k.secret); this.code = code; await this.sealOld(api);
  },
  /** With the recovery code, after a forgotten password. False when the code is wrong. */
  async recover(api, code, password) {
    const { keys } = await api.rpc('my_keys'), secret = await unlock(keys.by_recovery, plainCode(code)); if (!secret) return false;
    await api.rpc('save_my_keys', { p_public: keys.public_key, p_by_password: await lock(secret, password) }); this.open(keys.public_key, secret); return true;
  },
  async newRecovery(api) { const k = this.key, code = newCode(), { keys } = await api.rpc('my_keys'); await api.rpc('save_my_keys', { p_public: k.pub, p_by_password: keys.by_password, p_by_recovery: await lock(k.secret, plainCode(code)) }); this.code = code; },
  /** What was written before there was a key. */
  async sealOld(api) { for (let i = 0; i < 20; i++) { const list = await api.rpc('my_readable_texts'); if (!list.length) return; await api.rpc('seal_my_texts', { p: await Promise.all(list.map(async (x) => ({ kind: x.kind, id: x.id, text: await seal(this.key.pub, x.text) }))) }); } },
  /** The text, or null when this device cannot read it. */
  async read(text) { if (!isSealed(text)) return text; const k = this.key; if (!k) return null; try { return await unseal(k.pub, k.secret, text); } catch { return null; } },
  /** For something new. Employees write with the owner's public key and cannot read it afterwards. */
  async write(api, text) { const pub = await api.rpc('my_public_key').catch((e) => { if (e.status === 404) return null; throw e; }); return pub ? seal(pub, text) : text; },
};
