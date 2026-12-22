// Encrypts a text so that only the owner's device can read it. The same format as web/js/vault.js and ios/.../PrivateText.swift:
// 'enc1:' + base64(one-time public key 65 | nonce 12 | AES-256-GCM text and tag), key = HKDF-SHA256(ECDH P-256, salt = both public keys, info 'gastrosmart-enc1').
const raw = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
export async function seal(publicKey: string, text: string): Promise<string> {
  const to = raw(publicKey), curve = { name: 'ECDH', namedCurve: 'P-256' }, s = crypto.subtle;
  const once = await s.generateKey(curve, true, ['deriveBits']) as CryptoKeyPair, mine = new Uint8Array(await s.exportKey('raw', once.publicKey));
  const secret = await s.deriveBits({ name: 'ECDH', public: await s.importKey('raw', to, curve, false, []) }, once.privateKey, 256);
  const salt = new Uint8Array([...mine, ...to]), info = new TextEncoder().encode('gastrosmart-enc1');
  const key = await s.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt, info }, await s.importKey('raw', secret, 'HKDF', false, ['deriveKey']), { name: 'AES-GCM', length: 256 }, false, ['encrypt']);
  const iv = crypto.getRandomValues(new Uint8Array(12)), box = new Uint8Array(await s.encrypt({ name: 'AES-GCM', iv }, key, new TextEncoder().encode(text)));
  return 'enc1:' + btoa(Array.from([...mine, ...iv, ...box], (b) => String.fromCharCode(b)).join(''));
}
