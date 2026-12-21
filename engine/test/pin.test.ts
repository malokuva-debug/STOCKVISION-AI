import test from 'node:test';
import assert from 'node:assert/strict';
import { hashPin, verifyPin, pinLookup, validatePinFormat, lockoutState, locationPolicy } from '../../backend/supabase/functions/_shared/pin.ts';

test('pin format: accepts 4-8 digits, rejects weak patterns', () => {
  assert.equal(validatePinFormat('4815'), null);
  assert.equal(validatePinFormat('730194'), null);
  for (const bad of ['123', '123456789', 'abcd', '1111', '0000', '1234', '4321', '123456', '12 34'])
    assert.notEqual(validatePinFormat(bad), null, bad);
});

test('hash/verify round trip; wrong pin and tampered hash fail', async () => {
  const stored = await hashPin('4815', { iterations: 1000 });
  assert.match(stored, /^pbkdf2-sha256\$1000\$/);
  assert.equal(await verifyPin('4815', stored), true);
  assert.equal(await verifyPin('4816', stored), false);
  const parts = stored.split('$'); parts[3] = parts[3].replace(/.$/, c => (c === 'A' ? 'B' : 'A'));
  assert.equal(await verifyPin('4815', parts.join('$')), false);
  assert.equal(await verifyPin('4815', 'garbage'), false);
});

test('same pin hashes differently each time (random salt)', async () => {
  assert.notEqual(await hashPin('4815', { iterations: 1000 }), await hashPin('4815', { iterations: 1000 }));
});

test('pin lookup is deterministic, keyed, and scoped to the location', async () => {
  const a = await pinLookup('pepper', 'loc-1', '4815');
  assert.equal(a, await pinLookup('pepper', 'loc-1', '4815'));
  assert.notEqual(a, await pinLookup('pepper', 'loc-2', '4815'));
  assert.notEqual(a, await pinLookup('other', 'loc-1', '4815'));
  assert.match(a, /^[0-9a-f]{64}$/);
});

const fail = (atMs: number) => ({ atMs, success: false });
test('lockout: 4 failures allowed, 5th locks for a minute, then unlocks', () => {
  const now = 1_000_000;
  assert.equal(lockoutState([1, 2, 3, 4].map(i => fail(now - i * 1000)), now).locked, false);
  const five = [1, 2, 3, 4, 5].map(i => fail(now - i * 1000));
  const s = lockoutState(five, now);
  assert.equal(s.locked, true);
  assert.ok(s.retryAfterMs > 50_000 && s.retryAfterMs <= 60_000);
  assert.equal(lockoutState(five, now + 61_000).locked, false);
});

test('lockout grows with repeated failures and a success resets it', () => {
  const now = 10_000_000;
  const ten = Array.from({ length: 10 }, (_, i) => fail(now - (10 - i) * 1000));
  assert.ok(lockoutState(ten, now).retryAfterMs > 3_000_000);
  const reset = [...ten, { atMs: now - 500, success: true }];
  assert.equal(lockoutState(reset, now).locked, false);
});

test('old failures outside the window are ignored; location policy is looser per device but caps abuse', () => {
  const now = 200_000_000;
  const old = Array.from({ length: 10 }, (_, i) => fail(now - 2 * 86_400_000 - i));
  assert.equal(lockoutState(old, now).locked, false);
  const many = Array.from({ length: 20 }, (_, i) => fail(now - i * 100));
  assert.equal(lockoutState(many, now, locationPolicy).locked, true);
  assert.equal(lockoutState(many.slice(0, 19), now, locationPolicy).locked, false);
});
