// Notifications with the app closed. On the iPhone only for the web app on the Home Screen (iOS 16.4 or newer), elsewhere in the browser.
import { lang, store } from './core.js';
const nav = globalThis.navigator ?? {};
export const phone = /iPhone|iPad|iPod/.test(nav.userAgent) || (nav.platform === 'MacIntel' && nav.maxTouchPoints > 1);
export const onHomeScreen = () => nav.standalone === true || matchMedia('(display-mode: standalone)').matches;
export const possible = () => 'serviceWorker' in nav && 'PushManager' in globalThis && 'Notification' in globalThis;
const key = (s) => Uint8Array.from(atob(s.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0)), text = (b) => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
const worker = async () => { await nav.serviceWorker.register('sw.js'); return nav.serviceWorker.ready; };
export async function current() { if (!possible()) return null; const r = await nav.serviceWorker.getRegistration(); return Notification.permission === 'granted' ? await r?.pushManager.getSubscription() ?? null : null; }
const tell = (api, s) => api.rpc('push_subscribe', { p_endpoint: s.endpoint, p_p256dh: text(s.getKey('p256dh')), p_auth: text(s.getKey('auth')), p_language: lang() });
async function subscribe(api) {
  const setup = await api.rpc('push_setup'); if (!setup.key) return null;
  const w = await worker(); let s = await w.pushManager.getSubscription(); const used = s?.options?.applicationServerKey;
  if (used && text(used) !== setup.key) { await s.unsubscribe(); s = null; }       // the server has a new key
  s ??= await w.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key(setup.key) });
  await tell(api, s); await language(api, true); return s;
}
/** Notifications come in the language that was chosen last. Kept in mind only once the server knows it, so a change without a connection is told later. */
export async function language(api, always = false) { const l = lang(); if (always || store.get('toldLanguage') !== l) { await api.rpc('push_language', { p_language: l }); store.set('toldLanguage', l); } }
/** Must be the first thing after a tap: the phone asks only then. Gives 'on', 'denied' or 'later'. */
export async function switchOn(api) { if (await Notification.requestPermission() !== 'granted') return Notification.permission === 'denied' ? 'denied' : 'later'; return await subscribe(api) ? 'on' : 'later'; }
export async function switchOff(api) { const s = await current(); if (!s) return; await api.rpc('push_unsubscribe', { p_endpoint: s.endpoint }).catch(() => {}); await s.unsubscribe(); }
/** At every start: the address of a phone can change, and so can the language. Never asks the phone for anything, that is only allowed after a tap. */
export async function keepUp(api) { await language(api); const s = await current(); if (s) { await nav.serviceWorker.register('sw.js'); await tell(api, s); } }
export const onTap = (go) => nav.serviceWorker?.addEventListener('message', (e) => { if (/^#\/[\w/-]*$/.test(e.data?.hash ?? '')) go(e.data.hash); });
