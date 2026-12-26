// Shared by all screens: drawing, languages, sign-in, server calls, dialogs.
import { KEY, URL_BASE } from './config.js';
import table from './i18n-data.js';
import { kindOf } from './kinds.js';

// ----- drawing: text is always text. There is no innerHTML anywhere, so nothing typed by a customer can become code. -----
export function h(tag, props, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props ?? {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'value' || k === 'checked' || k === 'disabled' || k === 'srcdoc' || k === 'selected') e[k] = v;
    else e.setAttribute(k === 'cls' ? 'class' : k, v === true ? '' : v);
  }
  e.append(...kids.flat(Infinity).filter((k) => k !== null && k !== undefined && k !== false).map((k) => k instanceof Node ? k : String(k)));
  return e;
}
const shapes = {
  bottle: 'M10 2h4v4l2 4v11H8V10l2-4zM8 13h8M8 17h8', food: 'M7 3v7a2 2 0 004 0V3M9 3v18M17 21V3c-3 1-4 5-4 9h4', goods: 'M4 8l8-4 8 4v9l-8 4-8-4zM4 8l8 4 8-4M12 12v9', more: 'M4 7h16M4 12h16M4 17h16', home: 'M4 11l8-7 8 7v9h-5v-6H9v6H4z', pulse: 'M3 12h4l3-8 4 16 3-8h4', video: 'M3 7h12v10H3zM15 11l6-3v8l-6-3z', venue: 'M4 21V4h10v17M14 9h6v12M7 8h4M7 12h4M7 16h4M3 21h18', gear: 'M12 8a4 4 0 100 8 4 4 0 000-8zM12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2',
  cash: 'M3 7h18v10H3zM12 10a2 2 0 100 4 2 2 0 000-4z', brain: 'M12 5a3 3 0 00-6 1 4 4 0 00-1 7 3 3 0 003 5 3 3 0 004 1zM12 5a3 3 0 016 1 4 4 0 011 7 3 3 0 01-3 5 3 3 0 01-4 1z', person: 'M12 4a4 4 0 100 8 4 4 0 000-8zM4 21c0-5 4-7 8-7s8 2 8 7', people: 'M9 5a3.5 3.5 0 100 7 3.5 3.5 0 000-7zM2 20c0-4 3-6 7-6s7 2 7 6M16 5.5a3 3 0 010 6M18 14.5c2.5.8 4 2.5 4 5.5',
  lock: 'M6 11h12v9H6zM8 11V8a4 4 0 018 0v3', key: 'M8 11a4 4 0 100 8 4 4 0 000-8zM11 12l9-9M17 6l3 3', right: 'M9 5l7 7-7 7', left: 'M15 5l-7 7 7 7', plus: 'M12 5v14M5 12h14', check: 'M5 13l4 4L19 7', warn: 'M12 4l9 16H3zM12 10v4M12 17v.5', stop: 'M8 3h8l5 5v8l-5 5H8l-5-5V8zM12 8v5M12 16v.5', trash: 'M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13', mail: 'M3 6h18v12H3zM3 7l9 7 9-7',
  megaphone: 'M4 10v4h3l9 5V5L7 10zM19 9c1.5 2 1.5 4 0 6', globe: 'M12 3a9 9 0 100 18 9 9 0 000-18zM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18', out: 'M14 4H5v16h9M10 12h11M17 8l4 4-4 4', clock: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 7v5l4 2', cup: 'M5 8h12v6a5 5 0 01-5 5h-2a5 5 0 01-5-5zM17 9h2a2 2 0 010 5h-2M8 3v2M12 3v2', bell: 'M6 17V11a6 6 0 0112 0v6l2 2H4zM10 21h4', camera: 'M4 8h4l2-3h4l2 3h4v11H4zM12 10a3.5 3.5 0 100 7 3.5 3.5 0 000-7z',
  info: 'M12 3a9 9 0 100 18 9 9 0 000-18zM12 11v5M12 8v.5', chart: 'M4 20V10h4v10M10 20V4h4v16M16 20v-7h4v7M3 20h18', file: 'M6 3h8l4 4v14H6zM14 3v4h4M12 10v7M9 14l3 3 3-3', search: 'M11 4a7 7 0 100 14 7 7 0 000-14zM16 16l5 5', x: 'M6 6l12 12M18 6L6 18', play: 'M7 4l13 8-13 8z', gift: 'M4 10h16v10H4zM3 7h18v3H3zM12 7v13M12 7c-5 0-5-4-2-4 2 0 2 4 2 4zM12 7c5 0 5-4 2-4-2 0-2 4-2 4z', edit: 'M4 20l1-5L16 4l4 4L9 19z', box: 'M4 6h16v12H4zM8 18v3M16 18v3M8 10h.500M8 14h.500M12 10h5M12 14h5', swap: 'M4 8h14l-4-4M20 16H6l4 4', copy: 'M8 8h12v12H8zM4 16V4h12', shield: 'M12 3l8 3v6c0 5-4 8-8 9-4-1-8-4-8-9V6z', list: 'M4 6h16M4 12h16M4 18h16', power: 'M12 3v9M7 6a8 8 0 1010 0', wifi: 'M3 9c5-5 13-5 18 0M6 13c3-3 9-3 12 0M10 17c1-1 3-1 4 0',
};
// filled, for the tabs and the lists
const solid = {
  home: 'M12 3L2.5 11.2H5V21h5.5v-6h3v6H19v-9.8h2.5z', video: 'M9 4L7.6 6H4a2 2 0 00-2 2v10a2 2 0 002 2h16a2 2 0 002-2V8a2 2 0 00-2-2h-3.6L15 4zM12 8.5a4.5 4.5 0 110 9 4.5 4.5 0 010-9zM12 10.7a2.3 2.3 0 100 4.6 2.3 2.3 0 000-4.6z', goods: 'M3 5h18v4H3zM4.5 10.5h15V20h-15zM9.5 13v1.8h5V13z',
  venue: 'M4 3h16l2 6a3 3 0 01-2 2.8V21h-5v-5H9v5H4v-9.2A3 3 0 012 9z', more: 'M3 5h18v3H3zM3 10.5h18v3H3zM3 16h18v3H3z', info: 'M12 2a10 10 0 100 20 10 10 0 000-20zM10.8 10.5h2.4V17h-2.4zM10.8 7h2.4v2.3h-2.4z', cup: 'M4 7h13v1h1.5a3.5 3.5 0 010 7H17a5 5 0 01-5 4H9a5 5 0 01-5-5zM17 10v3h1.3a1.5 1.5 0 000-3zM3 20.5h15V22H3z',
  chart: 'M3 12h4.5v9H3zM9.7 4h4.6v17H9.7zM16.5 8.5H21V21h-4.5z', people: 'M9 4a4 4 0 110 8 4 4 0 010-8zM2 20c0-4 3-6.5 7-6.5s7 2.5 7 6.5zM16.5 5.5a3.2 3.2 0 110 6.4 5.6 5.6 0 000-6.4zM17.6 20c0-2.6-.9-4.8-2.4-6.3 3.9-.4 6.8 2.2 6.8 6.3z', person: 'M12 3a4.5 4.5 0 110 9 4.5 4.5 0 010-9zM3.5 21c0-4.5 3.7-7.5 8.5-7.5s8.5 3 8.5 7.5z',
  cash: 'M2 6h20v12H2zM12 9a3 3 0 110 6 3 3 0 010-6z', brain: 'M7 7h10v10H7zM9 2h1.6v3H9zM13.4 2H15v3h-1.6zM9 19h1.6v3H9zM13.4 19H15v3h-1.6zM2 9h3v1.6H2zM2 13.4h3V15H2zM19 9h3v1.6h-3zM19 13.4h3V15h-3z', pulse: 'M3 4h18v7H3zM3 13h18v7H3zM6 6.5h3v2H6zM6 15.5h3v2H6z', clock: 'M12 2a10 10 0 100 20 10 10 0 000-20zM11 6h2v5.4l3.6 2.1-1 1.7-4.6-2.7z',
  lock: 'M7 10V8a5 5 0 0110 0v2h2v11H5V10zM9 10h6V8a3 3 0 00-6 0z', bell: 'M12 2a7 7 0 017 7v6l2 3H3l2-3V9a7 7 0 017-7zM9.5 19.5h5a2.5 2.5 0 01-5 0z', edit: 'M3 17.2V21h3.8L18 9.8 14.2 6zM15.6 4.6l3.8 3.8 1.6-1.6a1.4 1.4 0 000-2L19.2 3a1.4 1.4 0 00-2 0z', shield: 'M12 2l9 3.5v6c0 5.5-4 9-9 10.5-5-1.5-9-5-9-10.5v-6z', mail: 'M2 5h20v2l-10 6L2 7zM2 9.3l10 6 10-6V19H2z',
};
solid.camera = solid.video; export const filled = (name) => solid[name] ? icon(name, 'solid') : icon(name);
export function icon(name, cls = '') {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('class', 'icon ' + cls); s.setAttribute('aria-hidden', 'true'); p.setAttribute('d', (cls === 'solid' && solid[name]) || shapes[name] || shapes.right); s.append(p); return s;
}
export const logo = (large) => h('span', { cls: 'logo' + (large ? ' large' : '') }, h('img', { src: 'logo.png', alt: '', width: 34, height: 34 }), h('b', null, 'Gastro ', h('i', null, 'Smart')));

// ----- languages -----
export const LANGUAGES = [['sq', 'Shqip'], ['en', 'English']];
export const store = {      // a browser may refuse storage; then everything still works until the page is closed
  get(k, s = localStorage) { try { return JSON.parse(s.getItem('sv.' + k)); } catch { return memory[k] ?? null; } },
  set(k, v, s = localStorage) { memory[k] = v; try { v === null ? s.removeItem('sv.' + k) : s.setItem('sv.' + k, JSON.stringify(v)); } catch { /* memory only */ } },
};
const memory = {};
export const hasLanguage = () => LANGUAGES.some(([c]) => c === store.get('language'));
/** The chosen language, otherwise Albanian. */
export function lang() { return hasLanguage() ? store.get('language') : 'sq'; }
export function setLanguage(c) { store.set('language', c); applyLanguage(); }
export function applyLanguage() { document.documentElement.lang = lang(); document.documentElement.dir = 'ltr'; }
/** Same keys and texts as the iPhone app (built from its Translations.swift). */
export const tr = (text, ...args) => trIn(lang(), text, ...args);
export function trIn(language, text, ...args) { let i = 0; return (table[language]?.[text] ?? text).replace(/%[@d]/g, () => String(args[i++] ?? '')); }

const locale = () => lang() === 'en' ? 'en-GB' : lang();
const date = (d, o) => { try { return new Intl.DateTimeFormat(locale(), o).format(new Date(d)); } catch { return new Intl.DateTimeFormat('en-GB', o).format(new Date(d)); } };
// Browsers have no Albanian dates, so they are here.
const sq = () => lang() === 'sq' && !Intl.DateTimeFormat.supportedLocalesOf('sq').length;
const sqDay = (d) => { const x = new Date(d); return `${x.getDate()} ${['jan', 'shk', 'mar', 'pri', 'maj', 'qer', 'korr', 'gush', 'sht', 'tet', 'nën', 'dhj'][x.getMonth()]} ${x.getFullYear()}`; };
export const fmt = {
  money: (v, c) => { try { return new Intl.NumberFormat(locale(), { style: 'currency', currency: c }).format(v); } catch { return `${Number(v).toFixed(2)} ${c}`; } },
  day: (d) => sq() ? sqDay(d) : date(d, { dateStyle: 'medium' }), time: (d) => date(d, { timeStyle: 'short' }), dateTime: (d) => sq() ? `${sqDay(d)}, ${date(d, { timeStyle: 'medium' })}` : date(d, { dateStyle: 'medium', timeStyle: 'medium' }),
  weekday: (i) => sq() ? ['E hënë', 'E martë', 'E mërkurë', 'E enjte', 'E premte', 'E shtunë', 'E diel'][i] : date(Date.UTC(2024, 0, 1 + i, 12), { weekday: 'long', timeZone: 'UTC' }),      // 0 = Monday
  ago(d) {
    const s = Math.max(0, (Date.now() - new Date(d)) / 1000);
    if (sq()) return s < 60 ? 'tani' : (s < 3600 ? `${Math.round(s / 60)} min` : s < 86400 ? `${Math.round(s / 3600)} orë` : `${Math.round(s / 86400)} ditë`) + ' më parë';
    const f = new Intl.RelativeTimeFormat(locale(), { numeric: 'auto', style: 'short' });
    return s < 60 ? f.format(-Math.round(s), 'second') : s < 3600 ? f.format(-Math.round(s / 60), 'minute') : s < 86400 ? f.format(-Math.round(s / 3600), 'hour') : f.format(-Math.round(s / 86400), 'day');
  },
  greeting(name) { const n = new Date().getHours(), t = n >= 5 && n < 12 ? tr('Good Morning') : n >= 12 && n < 18 ? tr('Good Afternoon') : tr('Good Evening'); return name?.trim() ? `${t}, ${name.trim()}` : t; },
};

// ----- server -----
export class ApiError extends Error { constructor(status, text, said) { super(text); this.status = status; this.said = said; } }
export function message(e) {
  if (!(e instanceof ApiError)) { if (!(e instanceof TypeError)) console.error(e); return e instanceof TypeError ? tr('No connection. Check your network and try again.') : tr('Something went wrong. Please try again.'); }
  const t = e.message;
  if (t.includes('camera limit of the subscription')) return tr('The subscription has no free camera. Add one there first.');
  if (t.includes('location limit reached')) return tr('You have reached the venue limit of your account.');
  if (/Could not find the|schema cache|does not exist/.test(t)) return tr('The server needs the latest Gastro Smart database update.');
  if (e.status === 401) return tr('Your session has expired. Please sign in again.');
  if (e.status === 403) return tr("You don't have permission to do this.");
  if (e.status === 410) return tr('This recording has expired. Recordings are deleted after 48 hours.');
  return tr('Something went wrong. Please try again.');
}
async function request(method, path, { token, body, type = 'application/json', prefer, blob, upsert } = {}) {
  const headers = { apikey: KEY };
  if (token) headers.Authorization = 'Bearer ' + token;
  if (body !== undefined) headers['Content-Type'] = type;
  if (prefer) headers.Prefer = prefer;
  if (upsert) headers['x-upsert'] = 'true';
  const r = await fetch(URL_BASE + path, { method, headers, body: body === undefined ? undefined : type === 'application/json' ? JSON.stringify(body) : body, cache: 'no-store', signal: AbortSignal.timeout?.(60000) });
  if (!r.ok) { const j = await r.json().catch(() => ({})); throw new ApiError(r.status, j.error_description ?? j.msg ?? j.message ?? (typeof j.error === 'string' ? j.error : ''), j.said); }
  if (blob) return r.blob();
  const text = await r.text(); return text ? JSON.parse(text) : null;
}
const claims = (t) => { try { return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(t.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0)))); } catch { return {}; } };

export const auth = {
  get session() { return store.get('session'); },
  keep(r) { const c = claims(r.access_token); store.set('session', { access: r.access_token, refresh: r.refresh_token, until: Date.now() + Math.max(60, (r.expires_in ?? 3600) - 60) * 1000, id: c.sub, email: c.email }); },
  async signIn(email, password) { this.keep(await request('POST', '/auth/v1/token?grant_type=password', { body: { email, password } })); },
  forgot: (email) => request('POST', '/functions/v1/account-link', { body: { action: 'forgot', email } }),
  async useLink(kind, token) { const r = await request('POST', '/functions/v1/account-link', { body: { action: 'use', kind, token } }); await this.verify({ type: r.type, token_hash: r.token_hash }); },
  async verify(body) { const r = await request('POST', '/auth/v1/verify', { body }); store.set('choosePassword', true); this.keep(r); },
  async token() {
    const s = this.session; if (!s) throw new ApiError(401, '');
    if (s.until > Date.now()) return s.access;
    // One refresh at a time, also across tabs: a second one with the same key would sign the person out.
    const work = async () => {
      const now = this.session; if (!now) throw new ApiError(401, '');
      if (now.until > Date.now()) return now.access;
      try { this.keep(await request('POST', '/auth/v1/token?grant_type=refresh_token', { body: { refresh_token: now.refresh } })); }
      catch (e) { if (e instanceof ApiError && (e.status === 400 || e.status === 401)) { this.clear(); dispatchEvent(new Event('sv-signed-out')); throw new ApiError(401, ''); } throw e; }
      return this.session.access;
    };
    return navigator.locks ? navigator.locks.request('sv-refresh', work) : (refreshing ??= work().finally(() => { refreshing = null; }));
  },
  clear() { store.set('session', null); store.set('choosePassword', null); store.set('vault', null); store.set('venue', null, sessionStorage); clearImages(); },
  signOut() { const s = this.session; this.clear(); if (s) request('POST', '/auth/v1/logout?scope=local', { token: s.access, body: {} }).catch(() => {}); },
};
let refreshing = null;

/** Everything a signed-in person asks for. `employee` is an employee's own token instead of the account session. */
export class Api {
  constructor(employee) { this.employee = employee; }
  async token() { return this.employee ?? auth.token(); }
  get owner() { return this.employee ? claims(this.employee).owner_id : auth.session?.id; }
  async send(method, path, o = {}) { return request(method, path, { ...o, token: await this.token() }); }
  rpc(name, body = {}) { return this.send('POST', '/rest/v1/rpc/' + name, { body }); }
  rows(name, query) { return this.send('GET', `/rest/v1/${name}?${new URLSearchParams(query)}`); }
  patch(name, id, body) { return this.send('PATCH', `/rest/v1/${name}?id=eq.${encodeURIComponent(id)}`, { body, prefer: 'return=minimal' }); }
  fn(name, body) { return this.send('POST', '/functions/v1/' + name, { body }); }
  cameras(venue) { return this.rows('cameras', { select: 'id,name,kind,connection_state,last_seen_at,last_health_check_at,is_active', location_id: 'eq.' + venue, is_active: 'eq.true', order: 'created_at.asc' }); }
  activities(f = {}, limit = 30, before = null) {
    const from = f.period === 'today' ? new Date(new Date().setHours(0, 0, 0, 0)) : f.period === 'hour' ? new Date(Date.now() - 3600e3) : null;
    return this.rpc('activity_page', { p_location: f.venue || null, p_classifications: f.cls ? [f.cls] : null, p_status: f.status || null, p_camera: f.camera || null, p_query: f.query ?? '', p_limit: limit, p_from: from?.toISOString() ?? null, ...(before ? { p_before: before } : {}) });
  }
}
export const publicFn = (name, body) => request('POST', '/functions/v1/' + name, { body });

// ----- private pictures -----
const images = new Map();
function clearImages() { for (const u of images.values()) if (typeof u === 'string') URL.revokeObjectURL(u); images.clear(); photoLists.clear(); names = null; }
function load(api, key) {
  if (images.has(key)) return Promise.resolve(images.get(key));
  const p = api.send('GET', `/storage/v1/object/authenticated/reference-images/${key}`, { blob: true }).then((b) => { const u = URL.createObjectURL(b); images.set(key, u); return u; }, (e) => { if (!(e instanceof ApiError)) images.delete(key); return null; });
  images.set(key, p); return p;
}
export function picture(api, name, cls, fallback = 'venue') {
  const box = h('div', { cls: 'picture ' + cls }, icon(fallback));
  load(api, api.owner + '/' + name).then((u) => { if (typeof u === 'string') box.replaceChildren(h('img', { src: u, alt: '' })); });
  return box;
}
export const loadPicture = (api, key) => load(api, key).then((u) => typeof u === 'string' ? u : null), forgetPicture = (key) => images.delete(key);
/** Small, as JPEG. Drawing it again also removes the place where it was taken. Null when it is no picture. */
export async function readPhoto(file, size) {
  const b = await createImageBitmap(file).catch(() => null); if (!b) return null;
  const k = Math.min(1, size / Math.max(b.width, b.height)), c = h('canvas', { width: Math.round(b.width * k), height: Math.round(b.height * k) }), x = c.getContext('2d');
  x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(b, 0, 0, c.width, c.height);
  return new Promise((r) => c.toBlob(r, 'image/jpeg', 0.85));
}
/** Lets the person choose a photo and hands it over small. */
export function photoButton(label, got, size = 1400) {
  const input = h('input', { type: 'file', accept: 'image/*', cls: 'hidden', onchange: async () => {
    const file = input.files[0]; input.value = ''; if (!file) return;
    try {
      const jpeg = await readPhoto(file, size); if (!jpeg) { toast(tr('This image could not be read.')); return; }
      await got(jpeg);
    } catch (e) { toast(message(e)); }
  } });
  return h('label', { cls: 'button small quiet' }, icon('camera'), h('span', null, label), input);
}
const upload = (api, key, jpeg) => api.send('POST', `/storage/v1/object/reference-images/${key}`, { body: jpeg, type: 'image/jpeg', upsert: true }).then(() => { images.delete(key); });
export const pictureButton = (api, name, label, done) => photoButton(label, async (jpeg) => { await upload(api, `${api.owner}/${name}`, jpeg); toast(tr('Photo saved.')); done?.(); });

// ----- product photos: <owner>/products/<product>.jpg. The list says which products have one, so nothing is asked for in vain. -----
const photoLists = new Map(), photoKey = (owner, id) => `${owner}/products/${id}.jpg`;
function photoList(api, owner) {
  const have = photoLists.get(owner); if (have && Date.now() - have.at < 120000) return have.list;
  const list = api.send('POST', '/storage/v1/object/list/reference-images', { body: { prefix: owner + '/products', limit: 1000, offset: 0 } }).then((l) => {
    const now = new Map((l ?? []).map((f) => [f.name, f.updated_at]));
    if (have) have.list.then((old) => { for (const [n, at] of old) if (now.get(n) !== at) images.delete(`${owner}/products/${n}`); });      // changed on another device
    return now;
  }).catch(() => { photoLists.delete(owner); return new Map(); });
  photoLists.set(owner, { at: Date.now(), list }); return list;
}
/** What the product looks like: its photo, or a drawing of its kind until there is one. */
const plain = (t) => t.trim().replace(/\s+/g, ' ').toLowerCase(); let names = null;
/** The library product with this name. */
async function inLibrary(api, name) {
  if (!names || Date.now() - names.at > 300000) names = { at: Date.now(), list: api.rpc('library_list').catch(() => []) };
  return (await names.list).find((l) => [l.name, ...l.other_names].some((n) => plain(n) === plain(name)))?.id;
}
export function productArt(api, id, name, cls = '', owner = api.owner) {
  const box = h('span', { cls: 'art ' + cls }, icon(kindOf(name ?? '')[1]));
  if (id && owner) photoList(api, owner).then(async (l) => {
    let from = owner, of = id;
    if (!l.has(id + '.jpg')) { of = owner === 'library' ? null : await inLibrary(api, name ?? ''); from = 'library'; if (!of || !(await photoList(api, from)).has(of + '.jpg')) return; }        // without an own photo: how it looks in the library
    const u = await load(api, photoKey(from, of)); if (typeof u === 'string') { box.classList.add('photo'); box.replaceChildren(h('img', { src: u, alt: name ?? '' })); } });
  return box;
}
export const saveProductPhoto = async (api, owner, id, jpeg) => { await upload(api, photoKey(owner, id), jpeg); photoLists.delete(owner); };
export const removeProductPhoto = async (api, owner, id) => { await api.send('DELETE', `/storage/v1/object/reference-images/${photoKey(owner, id)}`); images.delete(photoKey(owner, id)); photoLists.delete(owner); };
export const hasProductPhoto = async (api, owner, id) => (await photoList(api, owner)).has(id + '.jpg');

// ----- pieces -----
export const card = (...k) => h('section', { cls: 'card' }, ...k);
export const pill = (text, color = '', dot = false) => h('span', { cls: 'pill ' + color }, dot && h('i'), text);
export const head = (title, sub, ...right) => h('header', { cls: 'head' }, h('div', null, h('h1', null, title), sub && h('p', null, sub)), h('div', { cls: 'right' }, ...right));
export const empty = (ic, title, text, ...more) => h('div', { cls: 'empty' }, icon(ic), h('b', null, title), h('p', null, text), ...more);
export const note = (text, color = '') => h('p', { cls: 'note ' + color }, text);
export const spinner = () => h('div', { cls: 'spinner', role: 'status', 'aria-label': '…' });
export const errorBar = (e, retry) => h('div', { cls: 'errorbar', role: 'alert' }, icon('warn'), h('span', null, typeof e === 'string' ? e : message(e)), retry && h('button', { cls: 'link', onclick: retry }, tr('Retry')));
export const group = (title, footer, ...rows) => h('section', { cls: 'group' }, title && h('h2', null, title), h('div', { cls: 'rows' }, ...rows), footer && h('p', null, footer));
export function row({ ic, color = 'blue', title, sub, value, valueColor = '', to, run, dot, danger, end }) {
  const inner = [dot && h('i', { cls: 'dot ' + dot }), ic && h('span', { cls: 'tile ' + color }, filled(ic)), h('span', { cls: 'grow' }, h('span', { cls: danger ? 'red' : '' }, title), sub && h('small', null, sub)), value !== undefined && value !== null && h('span', { cls: 'value ' + valueColor }, value), end, (to || run) && !danger && icon('right', 'chev')];
  return to ? h('a', { cls: 'row', href: '#/' + to }, ...inner) : run ? h('button', { cls: 'row', onclick: run }, ...inner) : h('div', { cls: 'row' }, ...inner);
}
export function toggle(title, on, change, sub, disabled) {
  const input = h('input', { type: 'checkbox', role: 'switch', checked: on, disabled, onchange: () => change(input.checked, input) });
  return h('label', { cls: 'row' }, h('span', { cls: 'grow' }, h('span', null, title), sub && h('small', null, sub)), input, h('span', { cls: 'switch' }));
}
export const field = (title, input, hint) => h('label', { cls: 'field' }, h('span', null, title), input, hint && h('small', null, hint));
export const select = (options, value, change) => { const s = h('select', { onchange: () => change?.(s.value) }, options.map(([v, t]) => h('option', { value: v }, t))); s.value = value; return s; };
/** A button that cannot be pressed twice while it works. What goes wrong is shown by `fail` or as a message below. */
export function action(label, work, { cls = '', ic, fail } = {}) {
  const b = h('button', { type: 'button', cls: 'button ' + cls, onclick: async () => {
    if (b.disabled) return; b.disabled = true; b.classList.add('busy');
    try { await work(b); } catch (e) { fail ? fail(e) : toast(message(e)); } finally { b.disabled = false; b.classList.remove('busy'); }
  } }, ic && icon(ic), label);
  return b;
}
export const back = (to, title) => h('a', { cls: 'back', href: '#/' + to }, icon('left'), title);

let toastTimer;
export function toast(text, { color = '', title, run } = {}) {
  document.querySelector('.toast')?.remove(); clearTimeout(toastTimer);
  const t = h('button', { cls: 'toast ' + color, role: 'status', onclick: () => { t.remove(); run?.(); } }, h('i', null, icon(color === 'green' ? 'check' : color === 'red' ? 'stop' : 'warn')), h('span', null, title && h('b', null, title), text), icon('x'));
  document.body.append(t); toastTimer = setTimeout(() => t.remove(), 10000);
}
export function dialog(title, ...content) {
  const d = h('dialog', { 'aria-label': title, onclose: () => d.remove() }, h('header', null, h('h2', null, title), h('button', { cls: 'round', 'aria-label': tr('Cancel'), onclick: () => d.close() }, icon('x'))), h('div', { cls: 'body' }, ...content));
  document.body.append(d); d.showModal(); return d;
}
export function confirm(title, text, label, work, danger = true) {
  const d = dialog(title, h('p', null, text), h('div', { cls: 'buttons' }, h('button', { cls: 'button quiet', onclick: () => d.close() }, tr('Cancel')), action(label, async () => { await work(); d.close(); }, { cls: danger ? 'danger' : '', fail: (e) => { d.close(); toast(message(e)); } })));
}
export async function copy(text, button) { try { await navigator.clipboard.writeText(text); if (button) { button.replaceChildren(icon('check'), ' ' + tr('Code copied')); } } catch { /* the text is on the screen */ } }
export const timezones = (now) => { const all = Intl.supportedValuesOf?.('timeZone') ?? []; return [...new Set([now, 'UTC', ...all])].map((z) => [z, z.replaceAll('_', ' ')]); };
export const myZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
export const price = (t) => { const s = String(t).trim().replace(',', '.'); return /^\d{1,7}(\.\d+)?$/.test(s) ? Math.round(parseFloat(s) * 100) / 100 : null; };

// ----- moving around: #/page/argument -----
export const go = (to) => { if (location.hash === '#/' + to) dispatchEvent(new HashChangeEvent('hashchange')); else location.hash = '/' + to; };
export const here = () => location.hash.replace(/^#\/?/, '').split('?')[0].split('/').map(decodeURIComponent);

/** Menu plus pages. `pages[name](...args)` returns what to show. Pages in `live` are drawn again every 30 seconds, unless somebody is typing. */
/** A small red number on a tab, e.g. how many boxes are silent. */
export const badge = (tab, n) => document.querySelectorAll(`[data-tab="${tab}"]`).forEach((e) => { if (n > 0) e.dataset.badge = n > 99 ? '99+' : n; else delete e.dataset.badge; });
/** Every page begins the same way: arrow back, title in the middle, one button on the right. */
function topLine(all) {
  const arrow = all[0]?.matches?.('a.back') ? all[0] : null, rest = arrow ? all.slice(1) : all, first = rest[0];
  if (!first?.matches?.('.head,h1')) return all;
  const title = first.matches('h1') ? first : first.querySelector('h1'), sub = first.querySelector?.(':scope > div > p'), right = first.querySelector?.(':scope > .right'), many = right && (right.childNodes.length > 1 || right.querySelector('select') || right.textContent.length > 6), wide = right && right.childNodes.length && many;
  if (arrow) { arrow.className = 'arrow'; arrow.setAttribute('aria-label', tr('Back') + ': ' + arrow.textContent); arrow.replaceChildren(icon('left')); }
  return [h('header', { cls: 'bartop' }, arrow ?? h('span'), h('div', null, title, sub), h('span', { cls: 'end' }, !wide && right ? [...right.childNodes] : [])), wide && right, ...rest.slice(1)].filter(Boolean);
}
export function shell(root, { tabs, pages, start, live = [], accent = '', tick, title }) {
  const main = h('main', null), nav = h('nav', { 'aria-label': 'Gastro Smart' }, h('div', { cls: 'brand' }, logo(), title && h('small', null, title)), h('div', { cls: 'tabs' }, tabs.map(([id, name, ic]) => h('a', { href: '#/' + id, 'data-tab': id, draggable: 'false' }, filled(ic), h('span', null, name)))));
  root.replaceChildren(h('div', { cls: 'shell ' + accent }, nav, main));
  let run = 0, last = '';
  const draw = async (quiet = false) => {
    let [name, ...args] = here(); if (!Object.hasOwn(pages, name)) { name = start; args = []; }
    const mine = ++run, path = [name, ...args].join('/');
    const tab = pages[name].tab ?? name; nav.querySelectorAll('a').forEach((a) => a.toggleAttribute('aria-current', a.dataset.tab === tab));
    if (!quiet && path !== last) { main.replaceChildren(spinner()); scrollTo(0, 0); }
    last = path;
    try { const v = await pages[name](...args); if (mine === run) main.replaceChildren(...topLine([v].flat(Infinity).filter(Boolean))); }
    catch (e) { if (mine === run && !quiet) main.replaceChildren(errorBar(e, () => draw())); }
  };
  const changed = () => { document.querySelectorAll('dialog').forEach((d) => d.close()); draw(); };
  addEventListener('hashchange', changed);
  const timer = setInterval(() => {
    if (document.hidden) return; tick?.();
    const [name] = here(), typing = main.contains(document.activeElement) && /INPUT|TEXTAREA|SELECT/.test(document.activeElement.tagName);
    if (live.includes(Object.hasOwn(pages, name) ? name : start) && !typing && !document.querySelector('dialog') && !main.querySelector('video')) draw(true);
  }, 30000);
  draw(); tick?.();
  return { draw, stop() { run++; clearInterval(timer); removeEventListener('hashchange', changed); } };
}
