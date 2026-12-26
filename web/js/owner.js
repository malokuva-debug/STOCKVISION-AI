// The owner's screens: the same as in the iPhone app.
import * as push from './push.js';
import { libraryList, libraryPhoto, libraryPicker, taughtSign, teachDialog, teaching } from './teach.js';
import { hasProductPhoto, photoButton, productArt, removeProductPhoto, saveProductPhoto, Api, action, auth, back, card, confirm, copy, dialog, empty, errorBar, field, filled, fmt, go, group, h, head, icon, LANGUAGES, lang, logo, message, myZone, note, picture, pictureButton, pill, price, row, select, setLanguage, shell, spinner, store, timezones, toast, toggle, tr } from './core.js';
import { svg } from './svg.js';
import { kindOf } from './kinds.js';
import { reportPage, trendCard } from './report.js';
import { isSealed, seal, vault } from './vault.js';
import { activitiesPage, activityList, activityPage, cameraState, CLASSES, isOnline, noActivities, title } from './activities.js';

const CURRENCIES = ['EUR', 'ALL', 'MKD', 'RSD', 'BAM', 'CHF', 'GBP', 'USD', 'TRY', 'SEK', 'NOK', 'DKK', 'PLN', 'CZK', 'HUF', 'RON', 'BGN', 'CAD', 'AUD', 'AED'];
export const PERMISSIONS = ['activities.view', 'activities.acknowledge', 'activities.resolve', 'activities.note', 'camera.view', 'inventory.view'];
export const permissionName = (p) => ({ 'activities.view': tr('View activities'), 'activities.acknowledge': tr('Acknowledge activities'), 'activities.resolve': tr('Resolve activities'), 'activities.note': tr('Write internal notes'), 'camera.view': tr('View cameras'), 'inventory.view': tr('View inventory') })[p] ?? p;

export const subState = (s) => s.state === 'active' ? (s.open_amount > 0 ? tr('To pay') : tr('Active')) : s.state === 'unpaid' ? tr('Payment overdue') : s.state === 'disabled' ? tr('Switched off') : s.state === 'ended' ? tr('Ended') : tr('Not started');
export const subColor = (s) => s.state === 'active' ? (s.open_amount > 0 ? 'orange' : 'green') : s.state === 'none' ? '' : 'red';
const due = (s) => h('div', { cls: 'due' }, icon('cash'), h('div', null, h('b', null, tr('%@ to pay in cash', fmt.money(s.open_amount, s.currency))), s.due_at && h('small', null, new Date(s.due_at) < new Date() ? tr('Overdue since %@. The venue opens again when the payment is confirmed.', fmt.day(s.due_at)) : tr('Until %@, otherwise the venue closes by itself.', fmt.day(s.due_at)))));

async function subscriptionCards(api, only) {
  const d = await api.rpc('my_subscriptions'), again = () => dispatchEvent(new HashChangeEvent('hashchange'));
  return [...d.venues.filter((s) => !only || s.location_id === only).map((s) => card(
    h('div', { cls: 'between' }, h('h2', null, s.venue), pill(subState(s), subColor(s), true)),
    h('div', { cls: 'between' }, h('div', null, h('span', { cls: 'big' }, fmt.money(s.monthly, s.currency)), ' ', h('small', null, tr('a month'))), h('span', { cls: 'with' }, icon('video'), s.cameras)),
    s.open_amount > 0 && due(s), s.state === 'none' && note(tr('Contact Gastro Smart to start the subscription of this venue.')),
    s.state !== 'none' && s.until && toggle(tr('Renews automatically'), s.auto_renew, (on, input) => {
      const set = async (v) => { await api.rpc('set_auto_renew', { p_location: s.location_id, p_on: v }); again(); };
      if (on) set(true).catch((e) => { input.checked = false; toast(message(e)); });
      else { input.checked = true; confirm(tr('Stop the renewal?'), tr('%@ works until %@. After that it closes until you start again.', s.venue, fmt.day(s.until)), tr('Stop the renewal'), () => set(false)); }
    }, new Date(s.until) < new Date() ? tr('Ended on %@', fmt.day(s.until)) : s.auto_renew ? tr('Next month starts on %@', fmt.day(s.until)) : tr('Ends on %@', fmt.day(s.until)), s.state === 'disabled'),
    s.payments.slice(0, 6).map((p) => row({ title: p.kind === 'gift' ? tr('Free month') : p.kind === 'cameras' ? tr('More cameras (%d)', p.cameras) : tr('Subscription'), sub: `${fmt.day(p.from)} – ${fmt.day(p.to)}`, end: h('span', { cls: 'end' }, fmt.money(p.amount, p.currency), h('small', { cls: p.status === 'open' ? 'orange' : 'green' }, p.status === 'paid' ? tr('Paid') : p.status === 'waived' ? tr('Free') : tr('Pay by %@', fmt.day(p.due_at)))) })))),
  card(h('h2', null, tr('Paid in cash')), h('p', null, tr('%@ a month per venue, everything and 1 camera included. Every further camera %@ a month.', fmt.money(d.base, d.currency), fmt.money(d.camera, d.currency))), d.contact && h('b', { cls: 'blue' }, d.contact))];
}

export function languagePage(to, title) { return async () => [to && back(to, title), h('h1', null, tr('Language')), h('div', { cls: 'rows' }, LANGUAGES.map(([c, n]) => row({ title: n, run: () => { setLanguage(c); location.reload(); }, end: c === lang() && icon('check', 'blue') })))]; }
export function passwordForm(done, label = tr('Change password')) {
  const api = new Api(), one = h('input', { type: 'password', autocomplete: 'new-password' }), two = h('input', { type: 'password', autocomplete: 'new-password' }), info = h('small', null, tr('At least 8 characters.'));
  const b = action(label, async () => { await api.send('PUT', '/auth/v1/user', { body: { password: one.value, data: { must_change_password: false, invited: false } } }); const password = one.value; one.value = two.value = ''; await done(password); });
  const f = () => { b.disabled = one.value.length < 8 || one.value !== two.value; info.textContent = two.value && one.value !== two.value ? tr('The passwords do not match.') : tr('At least 8 characters.'); };
  one.oninput = two.oninput = f; f();
  return h('form', { cls: 'stack', onsubmit: (e) => { e.preventDefault(); if (!b.disabled) b.click(); } }, field(tr('New password'), one), field(tr('Repeat the password'), two), info, b, h('button', { cls: 'hidden', type: 'submit' }));
}

/** The only moment this code can be seen. It has to be kept outside this app. */
export function showRecoveryCode() {
  const code = vault.code; vault.code = null; if (!code) return;
  const copied = h('button', { cls: 'button quiet', onclick: async () => { await copy(code); copied.replaceChildren(icon('check'), tr('Copied')); } }, icon('copy'), tr('Copy code'));
  const saved = h('input', { type: 'checkbox', onchange: () => { ok.disabled = !saved.checked; } }), ok = h('button', { cls: 'button wide', disabled: true, onclick: () => d.close() }, tr('Done'));
  const save = h('button', { cls: 'button quiet', onclick: () => { const u = URL.createObjectURL(new Blob([`Gastro Smart\n${auth.session?.email ?? ''}\n\n${tr('Recovery code')}: ${code}\n\n${tr('You need it when you forget your password. Nobody else has it, not even Gastro Smart.')}\n`], { type: 'text/plain' })), a = h('a', { href: u, download: 'Gastro-Smart-recovery-code.txt' }); document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(u), 60000); } }, icon('file'), tr('Save as file'));
  const d = dialog(tr('Your recovery code'), h('div', { cls: 'safe' }, icon('shield')), h('p', null, tr('Employee names and notes are now encrypted. Only you can read them. You need this code when you forget your password. Nobody else has it, not even Gastro Smart.')), h('p', { cls: 'code' }, code), h('div', { cls: 'buttons' }, copied, save), h('label', { cls: 'row boxed' }, saved, h('span', { cls: 'grow' }, tr('I have written it down or saved it.')), h('span', { cls: 'switch' })), ok);
  d.classList.add('must'); d.addEventListener('cancel', (e) => { if (!saved.checked) e.preventDefault(); });
}

const cover = (api, v, { to, run, open, notice, ic = 'right' }) => {
  const inner = [picture(api, v.id + '/venue.jpg', 'fill'), h('div', { cls: 'shade' }), h('div', { cls: 'pills' }, pill(v.is_active ? tr('Active') : tr('Inactive'), v.is_active ? 'green' : '', true), notice && pill(notice, 'orange'), open && pill(tr('Open now'), 'blue'), v.open_risks > 0 && pill(tr('%d to review', v.open_risks), 'orange')),
    h('div', { cls: 'words' }, h('div', { cls: 'grow' }, h('b', null, v.name), v.address && h('small', null, v.address), h('small', null, v.cameras_total === 0 ? tr('No cameras yet') : tr('%d of %d cameras online', v.cameras_online, v.cameras_total), v.last_activity_at && ' · ' + fmt.ago(v.last_activity_at))), h('span', { cls: 'round' }, icon(ic)))];
  return to ? h('a', { cls: 'cover' + (open ? ' on' : ''), href: '#/' + to }, ...inner) : h('button', { cls: 'cover', onclick: run }, ...inner);
};

function venueForm(title, v, save) {
  const name = h('input', { value: v.name ?? '', maxlength: 120 }), address = h('input', { value: v.address ?? '', maxlength: 200 }), zone = select(timezones(v.timezone ?? myZone()), v.timezone ?? myZone()), problem = h('div');
  const d = dialog(title, field(tr('Name'), name), field(tr('Address'), address), field(tr('Time zone'), zone, tr('Sales per day and recognition hours use this time zone.')), problem,
    action(tr('Save'), async () => { if (!name.value.trim()) return name.focus(); await save({ name: name.value.trim(), address: address.value.trim(), timezone: zone.value }); d.close(); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e)) }));
}
const createVenue = (api) => (v) => { const id = crypto.randomUUID(); return api.send('POST', '/rest/v1/locations', { body: { id, owner_id: api.owner, code: id.replaceAll('-', '').slice(0, 8).toUpperCase(), ...v }, prefer: 'return=minimal' }); };

// ----- venue PIN: checked on the server, never kept in the browser -----
function pinPad(api, venue, change, done) {
  let step = 'loading', digits = '', first = '', current = null, until = 0;
  const dots = h('div', { cls: 'dots', role: 'status' }), says = h('p', { cls: 'says' }), what = h('h2'), forgot = h('button', { cls: 'link', onclick: () => confirm(tr('Forgot PIN?'), tr('Sign in to your account again, then open this venue to choose a new PIN.'), tr('Sign in again'), () => { store.set('pinReset', venue.id); auth.signOut(); location.reload(); }) }, tr('Forgot PIN?'));
  const names = { enter: change ? tr('Enter the current PIN') : tr('Enter the venue PIN'), create: tr('Choose a 4-digit PIN'), confirm: tr('Repeat the PIN') };
  const show = (text = '') => { what.textContent = names[step] ?? ''; dots.replaceChildren(...[0, 1, 2, 3].map((i) => h('i', { cls: i < digits.length ? 'on' : '' }))); dots.setAttribute('aria-label', `${digits.length} / 4`); says.textContent = text || (step === 'create' ? tr('You will need it every time this venue is opened.') : ''); forgot.hidden = step !== 'enter'; };
  const weak = (p) => /^(\d)\1+$/.test(p) || '0123456789 9876543210'.includes(p);
  const locked = (seconds) => { until = Date.now() + seconds * 1000; const t = () => { const l = Math.ceil((until - Date.now()) / 1000); if (!box.isConnected) return; says.textContent = l > 0 ? tr('Too many wrong attempts. Try again in %@.', `${Math.floor(l / 60)}:${String(l % 60).padStart(2, '0')}`) : tr('You can try again now.'); if (l > 0) setTimeout(t, 1000); }; t(); };
  const full = async () => {
    const pin = digits; digits = '';
    try {
      if (step === 'enter') {
        const r = await api.rpc('verify_venue_pin', { p_location: venue.id, p_pin: pin });
        if (r.status === 'ok') { if (!change) return done(); current = pin; step = 'create'; return show(); }
        if (r.status === 'not_set') { step = 'create'; return show(); }
        show(); dots.classList.add('shake'); setTimeout(() => dots.classList.remove('shake'), 400);
        return r.status === 'locked' ? locked(r.retry_after ?? 60) : show(r.left > 0 ? tr('Wrong PIN. %d attempts left.', r.left) : tr('Wrong PIN.'));
      }
      if (step === 'create') { if (weak(pin)) return show(tr('This PIN is too easy to guess. Choose another one.')); first = pin; step = 'confirm'; return show(); }
      if (pin !== first) { step = 'create'; return show(tr('The PINs do not match. Start again.')); }
      const r = await api.rpc('set_venue_pin', { p_location: venue.id, p_pin: pin, p_current: current });
      if (r.status === 'ok') { store.set('pinReset', null); return done(); }
      step = 'create'; show(r.status === 'not_allowed' || r.status === 'wrong' ? tr('This venue already has a PIN. Enter it, or tap Forgot PIN.') : r.status === 'weak' ? tr('This PIN is too easy to guess. Choose another one.') : r.status === 'sign_in_again' ? tr('Sign in to your account again, then open this venue to choose a new PIN.') : tr('Something went wrong. Please try again.'));
    } catch (e) { show(message(e)); }
  };
  let working = false;
  const press = async (n) => { if (working || !names[step] || until > Date.now()) return; if (n === 'x') digits = digits.slice(0, -1); else if (digits.length < 4) digits += n; show(); if (digits.length === 4) { working = true; await full(); working = false; } };
  const box = h('div', { cls: 'pin', tabindex: 0, onkeydown: (e) => { if (/^\d$/.test(e.key)) press(e.key); else if (e.key === 'Backspace') press('x'); } }, picture(api, venue.id + '/venue.jpg', 'circle'), h('b', null, venue.name), what, dots, says,
    h('div', { cls: 'keys' }, ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'x'].map((k) => k === '' ? h('span') : h('button', { type: 'button', 'aria-label': k === 'x' ? tr('Delete') : k, onclick: () => press(k) }, k === 'x' ? '⌫' : k))), forgot);
  (async () => { try { const have = await api.rpc('venues_with_pin'); step = have.includes(venue.id) && !(store.get('pinReset') === venue.id && !change) ? 'enter' : 'create'; show(); } catch (e) { show(message(e)); } box.focus(); })();
  show(); return box;
}

/** After signing in: choose a venue and enter its PIN. */
export function venueGate(root, opened, signOut) {
  const api = new Api();
  const draw = async () => {
    const page = h('main', { cls: 'gate' }, spinner()); root.replaceChildren(page);
    try {
      const [venues, subs, profile] = await Promise.all([api.rpc('venue_overview'), api.rpc('my_subscriptions'), api.rows('owners', { select: 'display_name', id: 'eq.' + api.owner })]);
      const of = Object.fromEntries(subs.venues.map((s) => [s.location_id, s]));
      const choose = (v) => {
        if (of[v.id] && of[v.id].state !== 'active') return closed(v);
        const d = dialog(tr('Venue PIN'), pinPad(api, v, false, () => { d.close(); store.set('venue', { id: v.id, name: v.name }, sessionStorage); opened(); }));
      };
      page.replaceChildren(...[h('div', { cls: 'between' }, logo(), h('div', { cls: 'buttons' }, select(LANGUAGES, lang(), (c) => { setLanguage(c); location.reload(); }), h('button', { cls: 'button small quiet', onclick: signOut }, tr('Sign out')))),
        h('h1', null, fmt.greeting(profile[0]?.display_name)), h('p', null, tr('Choose a venue and enter its PIN')),
        venues.length === 0 && empty('venue', tr('No venues yet'), tr('Create your bar or restaurant to get started.')),
        h('div', { cls: 'covers' }, venues.map((v) => cover(api, v, { run: () => choose(v), ic: of[v.id]?.state === 'active' ? 'lock' : 'cash', notice: of[v.id] && of[v.id].state !== 'active' ? subState(of[v.id]) : null }))),
        h('button', { cls: 'button quiet wide', onclick: () => venueForm(tr('New venue'), {}, async (x) => { await createVenue(api)(x); draw(); }) }, icon('plus'), tr('Add venue'))].filter(Boolean));
    } catch (e) { page.replaceChildren(logo(), errorBar(e, draw), h('button', { cls: 'button quiet', onclick: signOut }, tr('Sign out'))); }
  };
  const closed = async (v) => {
    const page = h('main', { cls: 'gate' }, spinner()); root.replaceChildren(page);
    const top = [h('button', { cls: 'back', onclick: draw }, icon('left'), tr('Back')), h('div', { cls: 'errorbar' }, icon('lock'), h('span', null, tr('This venue is closed until its subscription runs. Your data is kept, the 48-hour rule still applies.')), h('button', { cls: 'link', onclick: draw }, tr('Check again')))];
    try { page.replaceChildren(...top, ...await subscriptionCards(api, v.id)); } catch (e) { page.replaceChildren(...top, errorBar(e, () => closed(v))); }
  };
  draw();
}

/** Sales of this month and of the last 7 days, for the dashboard. Without the reports of migration 0025 it simply stays away. */
async function recentSales(api, id) {
  const n = new Date(), day = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`, first = day(new Date(n.getFullYear(), n.getMonth(), 1)), week = day(new Date(n.getFullYear(), n.getMonth(), n.getDate() - 6));
  try { const r = await api.rpc('owner_report', { p_from: first < week ? first : week, p_to: day(n), p_location: id }); return { month: r.days.filter((d) => d.day >= first).reduce((a, d) => a + d.total, 0), week: r.days.filter((d) => d.day >= week) }; } catch { return { month: null, week: null }; }
}

/** One open venue. */
export function ownerApp(root, account, switchVenue, signOut) {
  const api = new Api(), open = store.get('venue', sessionStorage), id = open.id, has = (s) => account.services.includes(s), filter = {}, activities = (f) => { for (const k of ['venue', 'cls', 'status', 'camera', 'query', 'period']) filter[k] = f[k] ?? ''; go('activities'); };
  let pushed = false; push.keepUp(api).then(async () => { pushed = !!await push.current(); }).catch((e) => console.warn('push:', e.message));          // the server tells this device by itself
  let venues = [], prefs = null, known = null, wasOnline = null, currency = 'EUR';
  const loadVenues = async () => { venues = await api.rpc('venue_overview'); return venues.find((v) => v.id === id); };
  const defaults = { enabled: true, suspicious: true, action_required: true, confirmed_sale: false, camera_offline: true, sound: true, muted_location_ids: [] };
  const loadPrefs = async () => prefs ??= (await api.rows('notification_prefs', { select: Object.keys(defaults).join(',') }))[0] ?? { ...defaults };

  // New activities: 10 seconds inside the page, and as a notification of the browser when it is allowed and the page is in the background.
  const tick = async () => {
    try {
      const [recent, cameras] = await Promise.all([api.activities({}, 20), api.cameras(id), loadPrefs()]);
      const fresh = known ? recent.filter((a) => !known.has(a.id)) : []; known = new Set([...(known ?? []), ...recent.map((a) => a.id)]);
      const online = new Set(cameras.filter(isOnline).map((c) => c.id)), lost = cameras.find((c) => wasOnline?.has(c.id) && !online.has(c.id)); wasOnline = online;
      const wanted = prefs.enabled ? fresh.filter((a) => prefs[a.classification] && !prefs.muted_location_ids.includes(a.location_id)) : [], a = wanted.find((x) => x.classification === 'action_required') ?? wanted[0];
      const tell = (t, text, color, run) => { toast(text, { title: t, color, run }); if (document.hidden && !pushed && globalThis.Notification?.permission === 'granted') { const n = new Notification(t, { body: text, icon: 'icon-192.png' }); n.onclick = () => { focus(); run?.(); n.close(); }; } };
      if (a) tell(title(a), [a.product_name, a.venue_name].filter(Boolean).join(' · '), CLASSES[a.classification]?.[0], () => go('activity/' + a.id));
      else if (lost && prefs.enabled && prefs.camera_offline && !prefs.muted_location_ids.includes(id)) tell(tr('Camera offline'), `${lost.name} · ${open.name}`, 'red', () => go('camera'));
    } catch { /* the page itself shows problems */ }
  };

  const change = (now, before) => before > 0 ? [Math.round((now - before) / before * 100)].map((p) => [(p >= 0 ? '+' : '') + p + '%', p >= 0])[0] : null;
  const tile = (name, value, ic, text, color, run) => h('button', { cls: 'stat', onclick: run }, h('span', null, name, icon(ic)), h('b', null, value), pill(text, color));

  /** Notifications with the app closed, for this device. */
  const closedApp = async () => {
    const title = tr('Also when the app is closed'), step = (n, text) => h('li', null, text);
    if (!push.possible()) return group(title, null, h('div', { cls: 'boxed' }, push.phone && !push.onHomeScreen() ? [h('p', null, tr('On the iPhone this works from the Home Screen:')), h('ol', { cls: 'steps' }, step(1, tr('Open this page in Safari.')), step(2, tr('Tap the Share button, then Add to Home Screen.')), step(3, tr('Open Gastro Smart from the Home Screen and sign in.')), step(4, tr('Come back here: More, Notifications.')))] : h('p', null, tr('This browser cannot do that. On the iPhone it needs iOS 16.4 or newer.'))));
    if (Notification.permission === 'denied') return group(title, null, h('div', { cls: 'boxed' }, h('p', null, tr('Notifications are blocked for Gastro Smart. Allow them in the settings of the phone or browser, then come back.'))));
    pushed = !!await push.current();
    if (!pushed) return action(tr('Switch on for this device'), async () => { const r = await push.switchOn(api); if (r === 'later') toast(tr('Not switched on. Please try again and allow notifications.')); go('notifications'); }, { cls: 'wide', ic: 'bell' });
    return group(title, null, row({ ic: 'bell', title: tr('This device'), value: tr('On'), color: 'green' }), row({ ic: 'clock', title: tr('Send a test in 10 seconds'), run: async () => { try { await api.rpc('push_test'); toast(tr('Close the app now. The test arrives in about 10 seconds.'), { color: 'green' }); } catch (e) { toast(e.status === 413 ? tr('Please wait a moment.') : message(e)); } } }),
      row({ ic: 'power', title: tr('Switch off for this device'), run: async () => { await push.switchOff(api); go('notifications'); } }));
  };
  const addVenue = () => h('button', { cls: 'button small', onclick: () => venueForm(tr('New venue'), {}, async (x) => { await createVenue(api)(x); go('venues'); }) }, icon('plus'), tr('Add venue'));
  const productScreen = async (vid, top, again, name = tr('Products')) => {
    const [list, s, teach] = await Promise.all([api.rpc('owner_products', { p_location: vid }), api.rpc('dashboard_summary', { p_location: vid }), teaching(api)]);
    return productsPage(list, s.currency, { api, owner: api.owner, teach, save: (n, p, pid) => api.rpc('owner_save_product', { p_location: vid, p_name: n, p_price: p, p_id: pid }), remove: (pid) => api.rpc('owner_remove_product', { p_location: vid, p_id: pid }), again }, top, name);
  };
  const venueDetails = async (v, top, again) => {
    const [s, recent] = await Promise.all([api.rpc('dashboard_summary', { p_location: v.id }), api.activities({ venue: v.id }, 5)]), n = (t, x) => h('div', { cls: 'stat' }, h('span', null, t), h('b', null, x)), fact = (k, x) => h('div', { cls: 'fact' }, h('span', null, k), h('b', null, x));
    return [top, h('div', { cls: 'hero' }, picture(api, v.id + '/venue.jpg', 'fill'), pictureButton(api, v.id + '/venue.jpg', tr('Change photo'), again)), card(fact(tr('Name'), v.name), fact(tr('Address'), v.address || '—'), fact(tr('Time zone'), v.timezone.replaceAll('_', ' '))),
      h('div', { cls: 'rows' }, row({ ic: 'edit', title: tr('Name, address and time zone'), run: () => venueForm(tr('Edit venue'), v, async (x) => { await api.patch('locations', v.id, x); again(); }) }),
        row({ ic: 'power', title: v.is_active ? tr('Deactivate venue') : tr('Activate venue'), run: () => confirm(v.is_active ? tr('Deactivate venue') : tr('Activate venue'), v.name, v.is_active ? tr('Deactivate venue') : tr('Activate venue'), async () => { await api.patch('locations', v.id, { is_active: !v.is_active }); again(); }, v.is_active) })),
      v.id !== id && h('button', { cls: 'button wide', onclick: () => { const d = dialog(tr('Venue PIN'), pinPad(api, v, false, () => { d.close(); store.set('venue', { id: v.id, name: v.name }, sessionStorage); location.hash = '/dashboard'; location.reload(); })); } }, tr('Open this venue')),
      h('div', { cls: 'stats three' }, n(tr('Sales Today'), fmt.money(s.sales_today, s.currency)), n(tr('48 Hours Sales'), fmt.money(s.sales_48h, s.currency)), n(tr('To review'), s.open_risks)),
      h('div', { cls: 'between' }, h('h2', null, tr('Recent Activities')), h('button', { cls: 'link', onclick: () => activities({ venue: v.id }) }, tr('View All'))), recent.length ? activityList(recent, api) : note(tr('No activities in the last 48 hours')),
      venues.length === 1 && h('div', { cls: 'between' }, h('span', { cls: 'dim' }, tr('Another location?')), addVenue())];
  };
  const pages = {
    async dashboard() {
      const [v, s, recent, subs, profile, { month, week }] = await Promise.all([loadVenues(), api.rpc('dashboard_summary', { p_location: id }), api.activities({ venue: id }, 5), api.rpc('my_subscriptions'), api.rows('owners', { select: 'display_name', id: 'eq.' + api.owner }), recentSales(api, id)]);
      const sub = subs.venues.find((x) => x.location_id === id); if (sub && sub.state !== 'active') { switchVenue(); return ''; }
      currency = s.currency; const off = s.cameras_total - s.cameras_online, a = change(s.sales_today, s.sales_yesterday), b = change(s.sales_48h, s.sales_previous_48h);
      return [head(tr('Dashboard'), fmt.greeting(profile[0]?.display_name), h('button', { cls: 'round bell', 'aria-label': tr('Risk Activities') + ': ' + s.open_risks, onclick: () => activities({ venue: id, status: 'unresolved' }) }, icon('bell'), s.open_risks > 0 && h('i', null, s.open_risks > 99 ? '99+' : s.open_risks))),
        h('button', { cls: 'venuebar', 'aria-label': tr('Switch venue') + ': ' + (v?.name ?? open.name), onclick: switchVenue }, picture(api, id + '/venue.jpg'), h('span', { cls: 'grow' }, v?.name ?? open.name), icon('right', 'chev')), sub?.open_amount > 0 && h('a', { href: '#/subscription' }, due(sub)),
        h('button', { cls: 'money', onclick: () => activities({ venue: id, cls: 'confirmed_sale', period: 'today' }) }, h('span', null, tr('Sales Today')), h('b', null, fmt.money(s.sales_today, s.currency)), h('small', null, a ? (a[1] ? '↑ ' : '↓ ') + tr('%@ vs yesterday', a[0]) : tr('%d sales', s.sales_today_count)), svg('svg', { viewBox: '0 0 58 52', 'aria-hidden': 'true' }, ...[[0, 32], [21, 19], [42, 0]].map(([x, y]) => svg('rect', { x, y, width: 16, height: 52 - y, rx: 4 })))),
        h('div', { cls: 'stats' }, tile(tr('Month total'), month === null ? '—' : fmt.money(month, s.currency), 'cash', tr('Sales report'), '', () => go('report')),
          tile(tr('Cameras Active'), `${s.cameras_online} / ${s.cameras_total}`, 'video', s.cameras_total === 0 ? tr('No cameras yet') : off > 0 ? tr('%d offline', off) : tr('All online'), s.cameras_total === 0 ? '' : off > 0 ? 'orange' : 'green', () => go('camera')),
          tile(tr('48 Hours Sales'), fmt.money(s.sales_48h, s.currency), 'clock', b ? tr('%@ vs previous 48h', b[0]) : tr('%d sales', s.sales_48h_count), b ? (b[1] ? 'green' : 'orange') : '', () => activities({ venue: id, cls: 'confirmed_sale' })),
          tile(tr('Risk Activities'), String(s.open_risks), 'shield', s.open_risks > 0 ? tr('Needs attention') : tr('All clear'), s.open_risks > 0 ? 'orange' : 'green', () => activities({ venue: id, status: 'unresolved' }))),
        week && trendCard(week, s.currency),
        h('a', { cls: 'feature', href: '#/report' }, icon('chart'), h('span', { cls: 'grow' }, h('b', null, tr('Sales report')), h('small', null, tr('Revenue, products and venues, also as PDF'))), icon('right', 'chev')),
        h('div', { cls: 'between' }, h('h2', null, tr('Recent Activities')), h('button', { cls: 'link', onclick: () => activities({ venue: id }) }, tr('View All'))), recent.length ? activityList(recent, api) : noActivities()];
    },
    async activities() { if (!venues.length) await loadVenues(); return activitiesPage(api, filter, () => venues, back('dashboard', tr('Dashboard')))(); },
    activity: activityPage(api),
    async camera() {
      if (!has('cameras')) return [head(tr('Camera'), open.name), empty('lock', tr('Not part of your plan'), tr('Contact Gastro Smart to switch on venue cameras.'))];
      const [all, v, cuts] = await Promise.all([api.cameras(id), loadVenues(), api.rows('gateway_outages', { select: 'id,kind,started_at,ended_at', location_id: 'eq.' + id, order: 'started_at.desc', limit: 20 }).catch(() => [])]);
      const list = all.filter((c) => c.kind !== 'phone'), on = list.filter(isOnline).length;
      const hours = has('recognition') && row({ ic: 'pulse', color: v?.recognition_enabled === false ? 'gray' : 'green', title: v?.recognition_enabled === false ? tr('Recognition is switched off') : tr('Recognition is switched on'), value: tr('Hours'), to: 'schedule/' + id });
      return [head(tr('Camera'), open.name, list.length > 0 && pill(on === list.length ? tr('All cameras online') : tr('%d of %d cameras online', on, list.length), on === list.length ? 'green' : 'orange', true)),
        list.length === 0 && empty('video', tr('No cameras yet'), tr('Gastro Smart connects your DVR or IP cameras for you. Contact us to add one.')), hours && h('div', { cls: 'rows' }, hours),
        h('div', { cls: 'covers' }, list.map((c) => { const [t, color] = cameraState(c); return card(h('div', { cls: 'stage' }, icon('video', color), h('b', null, c.name), pill(t, color, true)),
          note(isOnline(c) ? tr('Recording at the venue. Live viewing in the app is not available yet; event recordings are in Activities.') : c.connection_state === 'unconfigured' ? tr('Waiting for the gateway at the venue. Gastro Smart support finishes this connection with you.') : tr('The camera is not sending pictures. Check its power and network.')),
          h('div', { cls: 'between' }, h('small', null, tr('Last picture'), ': ', c.last_seen_at ? fmt.ago(c.last_seen_at) : tr('Never')), h('button', { cls: 'link', onclick: () => activities({ venue: id, camera: c.id }) }, tr('Show its activities')))); })),
        cuts.length > 0 && card(h('h2', null, tr('Interruptions in the last 48 hours')), cuts.map((o) => h('div', { cls: 'row' }, icon(o.kind === 'power' ? 'power' : 'wifi', o.kind === 'power' ? 'orange' : 'blue'), h('span', { cls: 'grow' }, h('span', null, `${o.kind === 'power' ? tr('No power') : tr('No internet')} · ${fmt.day(o.started_at)}, ${fmt.time(o.started_at)} – ${fmt.time(o.ended_at)}`), h('small', null, o.kind === 'power' ? tr('Nothing was recorded during this time.') : tr('The cameras kept recording. Everything was sent afterwards.'))))))];
    },
    async venues() {
      await loadVenues(); if (venues.length === 1) return pages.venue(venues[0].id);
      const need = venues.filter((v) => v.open_risks > 0).length, sum = (k) => venues.reduce((n, v) => n + v[k], 0), n = (t, v, c = '') => h('div', null, h('small', null, t), h('b', { cls: c }, v));
      return [head(tr('Venues'), tr('Manage your business locations'), addVenue()),
        card(h('div', { cls: 'totals' }, n(tr('Venues'), venues.length), n(tr('Online cameras'), `${sum('cameras_online')} / ${sum('cameras_total')}`), n(tr('Need attention'), need, need ? 'orange' : 'green'))), h('div', { cls: 'rows' }, venues.map((v) => h('a', { cls: 'row place', href: '#/venue/' + v.id }, picture(api, v.id + '/venue.jpg'), h('span', { cls: 'grow' }, h('b', null, v.name), h('small', null, v.cameras_total === 0 ? tr('No cameras yet') : tr('%d of %d cameras online', v.cameras_online, v.cameras_total)), h('span', { cls: 'pills' }, pill(v.is_active ? tr('Active') : tr('Inactive'), v.is_active ? 'green' : ''), v.id === id && pill(tr('Open now'), 'blue'), v.open_risks > 0 && pill(tr('%d to review', v.open_risks), 'orange'))), icon('right', 'chev'))))];
    },
    /** The page of one venue: photo, name and the way to everything that belongs to it. */
    async venue(vid, part) {
      await loadVenues(); const v = venues.find((x) => x.id === vid); if (!v) return [back('venues', tr('Venues'))];
      const top = (title, to) => [to && back(to, tr('Back')), h('h1', null, title)].filter(Boolean), up = 'venue/' + vid, again = () => go(up + (part ? '/' + part : ''));
      if (part === 'details') return venueDetails(v, top(tr('Venue details'), up), again);
      if (part === 'products') return productScreen(vid, top(tr('Venue products'), up), again, v.name);
      if (part === 'cameras') {
        const cameras = await api.cameras(vid);
        return [top(tr('Camera settings'), up), group(tr('Cameras'), null, cameras.length ? cameras.map((c) => { const [t, color] = cameraState(c); return row({ dot: color || 'gray', title: c.name, value: t }); }) : note(tr('No cameras yet'))), !cameras.length && note(tr('Gastro Smart connects your DVR or IP cameras for you. Contact us to add one.')),
          has('recognition') && h('div', { cls: 'rows' }, row({ ic: 'clock', title: tr('Recognition hours'), value: v.recognition_enabled === false ? tr('Off') : tr('On'), to: 'schedule/' + vid }))];
      }
      if (part === 'access') return [top(tr('Manage access'), up), h('div', { cls: 'rows' }, has('workers') && row({ ic: 'people', title: tr('Employees'), sub: tr('Invite, permissions, remove access'), to: 'workers/' + vid }),
        row({ ic: 'lock', title: tr('Venue PIN'), value: tr('Change'), run: () => { const d = dialog(tr('Venue PIN'), pinPad(api, { id: vid, name: v.name }, true, () => { d.close(); toast(tr('The venue PIN was changed.'), { color: 'green' }); })); } }))];
      const line = (ic, title, to) => h('a', { cls: 'row line', href: '#/' + to }, filled(ic), h('span', { cls: 'grow' }, title), icon('right', 'chev'));
      return [top(tr('My venue'), venues.length > 1 && 'venues'), h('div', { cls: 'narrow stack' },
        h('section', { cls: 'venuecard' }, picture(api, vid + '/venue.jpg', 'wide'), h('div', { cls: 'between' }, h('b', null, v.name), pill(v.is_active ? tr('Active') : tr('Inactive'), v.is_active ? 'green' : ''))),
        h('div', { cls: 'rows lines' }, line('info', tr('Venue details'), up + '/details'), line('cup', tr('Venue products'), up + '/products'), line('chart', tr('Reports'), 'report/' + vid), line('camera', tr('Camera settings'), up + '/cameras'), line('people', tr('Manage access'), up + '/access')))];
    },
    async settings() {
      const [v, profile, subs] = await Promise.all([loadVenues(), api.rows('owners', { select: 'display_name', id: 'eq.' + api.owner }), api.rpc('my_subscriptions'), loadPrefs()]), sub = subs.venues.find((s) => s.location_id === id);
      return [h('h1', null, tr('Settings')), h('a', { cls: 'row boxed', href: '#/profile' }, picture(api, 'profile.jpg', 'circle', 'person'), h('span', { cls: 'grow' }, h('b', null, profile[0]?.display_name || tr('Add your name')), h('small', null, auth.session?.email), pill(tr('Business owner'), 'blue')), icon('right', 'chev')),
        h('button', { cls: 'row boxed', onclick: switchVenue }, picture(api, id + '/venue.jpg', 'square'), h('span', { cls: 'grow' }, h('small', null, tr('Open now')), h('b', null, v?.name ?? open.name)), pill(tr('Switch venue'), 'blue')),
        group(tr('Venue'), null, row({ ic: 'chart', title: tr('Sales report'), value: 'PDF', to: 'report' }), row({ ic: 'cash', color: 'green', title: tr('Subscription'), value: sub && subState(sub), valueColor: sub?.open_amount > 0 ? 'orange' : '', to: 'subscription' }),
          has('recognition') && row({ ic: 'clock', title: tr('Recognition hours'), value: v?.recognition_enabled === false ? tr('Off') : tr('On'), to: 'schedule/' + id }), has('workers') && row({ ic: 'people', color: 'green', title: tr('Employees'), to: 'workers' }),
          row({ ic: 'lock', color: 'purple', title: tr('Venue PIN'), value: tr('Change'), run: () => { const d = dialog(tr('Venue PIN'), pinPad(api, { id, name: v?.name ?? open.name }, true, () => { d.close(); toast(tr('The venue PIN was changed.'), { color: 'green' }); })); } })),
        group(tr('General'), null, row({ ic: 'bell', color: 'red', title: tr('Notifications'), value: !prefs.enabled ? tr('Off') : globalThis.Notification?.permission === 'denied' ? tr('Blocked') : tr('On'), to: 'notifications' }), row({ ic: 'globe', color: 'green', title: tr('Language'), value: LANGUAGES.find(([c]) => c === lang())[1], to: 'language' })),
        group(tr('Security'), tr('Recordings and activities are deleted automatically after 48 hours. This cannot be extended.'), vault.state !== 'off' && row({ ic: 'shield', color: 'purple', title: tr('Private data'), value: vault.state === 'open' ? tr('Encrypted') : vault.state === 'locked' ? tr('Locked') : tr('Not encrypted yet'), valueColor: vault.state === 'open' ? 'green' : 'orange', to: 'private' }), row({ ic: 'key', color: 'gray', title: tr('Change password'), to: 'password' }), row({ ic: 'out', color: 'red', title: tr('Sign out'), danger: true, run: () => confirm(tr('Sign out?'), auth.session?.email ?? '', tr('Sign out'), async () => signOut()) }))];
    },
    async profile() {
      const p = (await api.rows('owners', { select: 'display_name,currency', id: 'eq.' + api.owner }))[0] ?? { display_name: '', currency: 'EUR' }, name = h('input', { value: p.display_name, maxlength: 80 }), money = select([...new Set([p.currency, ...CURRENCIES])].map((c) => [c, c]), p.currency);
      return [back('settings', tr('Settings')), h('h1', null, tr('Profile')), card(h('div', { cls: 'center' }, picture(api, 'profile.jpg', 'circle large', 'person'), pictureButton(api, 'profile.jpg', tr('Change photo'), () => go('profile'))), field(tr('Your name or business name'), name, tr('This name is shown in the app and in greetings.')), field(tr('Email'), h('input', { value: auth.session?.email ?? '', disabled: true })), field(tr('Currency'), money),
        action(tr('Save'), async () => { await api.patch('owners', api.owner, { display_name: name.value.trim(), currency: money.value }); toast(tr('Saved.'), { color: 'green' }); }, { cls: 'wide' }))];
    },
    async products() {
      return productScreen(id, null, () => go('products'));
    },
    async subscription() { return [back('settings', tr('Settings')), h('h1', null, tr('Subscription')), ...await subscriptionCards(api)]; },
    async schedule(vid = id) { return schedulePage(api, venues.find((v) => v.id === vid) ?? (await loadVenues(), venues.find((v) => v.id === vid))); },
    async workers(vid) { await loadVenues(); return workersPage(api, venues, vid ?? id, vid); },
    async notifications() {
      await loadPrefs(); const save = async (k, v, input) => { const old = prefs; prefs = { ...prefs, [k]: v }; try { await api.send('POST', '/rest/v1/notification_prefs?on_conflict=owner_id', { body: { ...prefs, owner_id: api.owner }, prefer: 'resolution=merge-duplicates,return=minimal' }); if (k === 'enabled') go('notifications'); } catch (e) { prefs = old; input.checked = !input.checked; toast(message(e)); } };
      const t = (name, k) => toggle(name, prefs[k], (on, i) => save(k, on, i), null, k !== 'enabled' && !prefs.enabled);
      return [back('settings', tr('Settings')), h('h1', null, tr('Notifications')), h('div', { cls: 'rows' }, t(tr('Notifications'), 'enabled')), prefs.enabled && await closedApp(),
        h('div', { cls: 'rows' }, t(tr('Action Required'), 'action_required'), t(tr('Suspicious'), 'suspicious'), t(tr('Confirmed Sale'), 'confirmed_sale'), t(tr('Camera offline'), 'camera_offline')),
        group(tr('Venues'), null, venues.map((v) => toggle(v.name, !prefs.muted_location_ids.includes(v.id), (on, i) => save('muted_location_ids', [...prefs.muted_location_ids.filter((x) => x !== v.id), ...(on ? [] : [v.id])], i), null, !prefs.enabled)))];
    },
    language: languagePage('settings', tr('Settings')),
    async password() { return [back('settings', tr('Settings')), h('h1', null, tr('Change password')), card(passwordForm(async (password) => { vault.password = password; try { await vault.ready(api); } catch { vault.password = null; toast(tr('The password was changed, but your private data still opens with the old one. Sign out and in again.')); return; } toast(tr('Password changed.'), { color: 'green' }); if (vault.code) showRecoveryCode(); }))]; },
    async private() { return privatePage(api); },
    async report(vid) { if (!venues.length) await loadVenues(); return reportPage(api, 'owner', vid ? back('venue/' + vid, tr('My venue')) : back('dashboard', tr('Dashboard')), venues, vid); },
  };
  for (const [p, t] of Object.entries({ activities: 'dashboard', activity: 'dashboard', venue: 'venues', profile: 'settings', subscription: 'settings', private: 'settings', report: 'dashboard', schedule: 'settings', workers: 'settings', notifications: 'settings', language: 'settings', password: 'settings' })) pages[p].tab = t;
  return shell(root, { title: open.name, start: 'dashboard', live: ['dashboard', 'camera', 'venues'], tick, pages, tabs: [['dashboard', tr('Dashboard'), 'home'], ['camera', tr('Camera'), 'video'], ['products', tr('Products'), 'goods'], ['venues', tr('Venue'), 'venue'], ['settings', tr('More'), 'more']] });
}

/** Name and price, nothing else. Also used by the Super Admin. */
export function productsPage(list, currency, on, top, name) {
  const edit = async (p) => {
    const n = h('input', { value: p?.name ?? '', maxlength: 120 }), v = h('input', { value: p?.price ?? '', inputmode: 'decimal', placeholder: '0.00' }), problem = h('div'), plain = (t) => t.trim().replace(/\s+/g, ' ').toLowerCase();
    const library = p ? [] : (await libraryList(on.api)).filter((l) => !all0.some((x) => [l.name, ...l.other_names].some((m) => plain(m) === plain(x.name))));
    let photo = null, gone = false, had = p ? await hasProductPhoto(on.api, on.owner, p.id) : false;
    // the photo is only for the eye: how the product looks, in lists and next to every sale
    const show = h('div', { cls: 'preview' }), draw = () => {
      const url = photo && URL.createObjectURL(photo), some = photo || (had && !gone);
      show.replaceChildren(photo ? h('span', { cls: 'art photo' }, h('img', { src: url, alt: '', onload: () => URL.revokeObjectURL(url) })) : productArt(on.api, gone ? null : p?.id, p?.name ?? '', '', on.owner),
        h('div', { cls: 'buttons' }, photoButton(some ? tr('Change photo') : tr('Add photo'), (jpeg) => { photo = jpeg; gone = false; draw(); }, 900), some && h('button', { type: 'button', cls: 'link red', onclick: () => { photo = null; gone = true; draw(); } }, tr('Remove photo'))));
    }; draw();
    const d = dialog(p ? tr('Edit product') : tr('New product'), show, field(tr('Name'), n), library.length > 0 && libraryPicker(on.api, library, n, async (l) => { v.focus(); const b = await libraryPhoto(on.api, l.id); if (b && n.value === l.name) { photo = b; gone = false; draw(); } }), field(tr('Price') + (currency ? ` (${currency})` : ''), v), problem,
      ...[!p && on.teach?.allowed && 'teach', 'save'].filter(Boolean).map((what) => action(what === 'teach' ? tr('Save and take pictures') : tr('Save'), async () => {
        const x = price(v.value); if (!n.value.trim()) return n.focus(); if (x === null) return v.focus();
        const id = await on.save(n.value.trim(), x, p?.id ?? null);
        try { if (photo) await saveProductPhoto(on.api, on.owner, id ?? p.id, photo); else if (gone && had) await removeProductPhoto(on.api, on.owner, p.id); } catch (e) { toast(`${tr('The product is saved, but not its photo.')} ${message(e)}`); }
        d.close(); if (what === 'teach') teachDialog(on.api, on.owner, { id, name: n.value.trim() }, on.again); else on.again();
      }, { cls: what === 'teach' ? 'wide shoot' : 'wide' + (!p && on.teach?.allowed ? ' quiet' : ''), ic: what === 'teach' && 'camera', fail: (e) => problem.replaceChildren(errorBar(e.status === 409 ? tr('You already have a product with this name.') : e)) })),
      !p && on.teach?.allowed && note(tr('Not in the default dataset? Photograph it full, half and empty with the phone and the cameras of this venue learn it.')),
      p && on.teach?.allowed && h('button', { type: 'button', cls: 'button quiet wide', onclick: () => { d.close(); teachDialog(on.api, on.owner, p, on.again); } }, icon('camera'), h('span', null, tr('Teach the camera')), taughtSign(on.teach, p.id)),
      p && action(tr('Delete product'), async () => { d.close(); confirm(tr('Delete this product?'), `${p.name}. ${tr('It disappears from this venue only. Past sales stay.')}`, tr('Delete'), async () => { await on.remove(p.id); on.again(); }); }, { cls: 'quiet red' }));
    if (!p) n.focus();
  };
  // the default products of the library arrive without a price: enter it for what is sold, delete the rest
  const all0 = list; let open = list.filter((p) => p.price === null); list = list.filter((p) => p.price !== null);
  const todo = h('div', { cls: 'stack' }), prices = new Map(), trouble = h('div');
  const drawTodo = () => {
    if (!open.length) { todo.replaceChildren(); return; }
    todo.replaceChildren(h('section', { cls: 'card unpriced' }, h('div', { cls: 'between' }, h('h2', null, tr('Without a price: %d', open.length)), h('button', { cls: 'link red', onclick: () => confirm(tr('Delete all without a price?'), tr('You can add them again at any time.'), tr('Delete'), async () => { for (const p of [...open]) { await on.remove(p.id); open = open.filter((x) => x !== p); } on.again(); }) }, tr('Delete all'))),
      note(tr('Enter the price of what you sell and delete the rest. Only products with a price are counted.')),
      h('div', { cls: 'pricelist' }, open.map((p) => h('div', { cls: 'priceline' }, productArt(on.api, p.id, p.name, '', on.owner), h('b', null, p.name),
        h('input', { inputmode: 'decimal', placeholder: '0.00', 'aria-label': `${tr('Price')} ${p.name}`, value: prices.get(p.id) ?? '', oninput: (e) => prices.set(p.id, e.target.value), onkeydown: (e) => { if (e.key !== 'Enter') return; e.preventDefault(); const all = [...todo.querySelectorAll('input')], next = all[all.indexOf(e.target) + 1]; next ? next.focus() : e.target.blur(); } }),
        h('button', { cls: 'link red', 'aria-label': tr('Remove %@', p.name), onclick: async () => { try { await on.remove(p.id); open = open.filter((x) => x !== p); prices.delete(p.id); drawTodo(); } catch (e) { trouble.replaceChildren(errorBar(e)); } } }, icon('x'))))), trouble,
      action(tr('Save prices'), async () => {
        trouble.replaceChildren(); let bad = 0, n = 0;
        for (const p of [...open]) { const text = (prices.get(p.id) ?? '').trim(); if (!text) continue; const x = price(text); if (x === null) { bad++; continue; } await on.save(p.name, x, p.id); open = open.filter((q) => q !== p); n++; }
        if (bad) { drawTodo(); trouble.replaceChildren(errorBar(tr('Some prices are not a number.'))); } else if (n) on.again();
      }, { cls: 'wide', fail: (e) => { drawTodo(); trouble.replaceChildren(errorBar(e)); } })));
  };
  drawTodo();
  let kind = '', words = ''; const goods = h('div', { cls: 'goods' }), chips = h('div', { cls: 'chips' }), all = list.map((p) => ({ ...p, kind: kindOf(p.name) })), kinds = [['drink', tr('Drinks')], ['food', tr('Food')], ['other', tr('Other')]].filter(([k]) => all.some((p) => p.kind[0] === k));
  const draw = () => {
    chips.replaceChildren(...[['', tr('All')], ...kinds].map(([k, t]) => h('button', { cls: 'chip blue' + (k === kind ? ' on' : ''), 'aria-pressed': String(k === kind), onclick: () => { kind = k; draw(); } }, t)));
    const shown = all.filter((p) => (!kind || p.kind[0] === kind) && p.name.toLowerCase().includes(words.trim().toLowerCase()));
    goods.replaceChildren(...(shown.length ? shown.map((p) => h('button', { cls: 'good', onclick: () => edit(p) }, taughtSign(on.teach, p.id), productArt(on.api, p.id, p.name, '', on.owner), h('b', null, p.name), p.price === null ? h('span', { cls: 'orange' }, tr('Add price')) : h('span', null, currency ? fmt.money(p.price, currency) : Number(p.price).toFixed(2)))) : [note(tr('Nothing found'))]));
  };
  draw();
  const left = on.teach?.allowed ? list.filter((p) => !on.teach.products[p.id]?.ready).length : 0;
  return [top, head(name, null, h('button', { cls: 'button small', onclick: () => edit() }, icon('plus'), tr('Add'))), list.length > 6 && h('label', { cls: 'search' }, icon('search'), h('input', { type: 'search', placeholder: tr('Search products'), 'aria-label': tr('Search products'), oninput: (e) => { words = e.target.value; draw(); } })), kinds.length > 1 && chips, on.teach?.allowed && list.length > 0 && h('div', { cls: 'teachline' }, icon('camera'), h('span', null, left ? tr('Products that still need pictures for the camera: %d', left) : on.teach.boxes_ready < on.teach.boxes ? tr('All products have pictures. The recorder box is loading them.') : tr('The camera knows all products.'))), todo, list.length ? goods : !all0.length && empty('cup', tr('No products yet'), tr('Add what you sell with its price. Sales are calculated from these prices.'))];
}

/** Encrypted employee names and notes: what it is, and the way back after a forgotten password. */
function privatePage(api) {
  const again = () => { go('private'); if (vault.code) showRecoveryCode(); }, pass = () => h('input', { type: 'password', autocomplete: 'current-password' }), problem = h('div'), wrong = (e) => problem.replaceChildren(errorBar(e.status === 400 ? tr('Wrong password.') : e)), check = (p) => auth.signIn(auth.session.email, p.value);
  const top = [back('settings', tr('Settings')), h('h1', null, tr('Private data'))], about = card(h('div', { cls: 'safe ' + (vault.state === 'open' ? 'on' : '') }, icon(vault.state === 'open' ? 'shield' : 'lock')), h('h2', { cls: 'middle' }, vault.state === 'open' ? tr('Only you can read it') : vault.state === 'locked' ? tr('Locked on this device') : tr('Not encrypted yet')),
    h('p', { cls: 'middle' }, tr('Names of employees, internal notes and labels of join codes are encrypted with your own key. Gastro Smart stores them, but cannot open them.')));
  if (vault.state === 'open') return [...top, h('div', { cls: 'narrow stack' }, about, group(tr('Recovery code'), tr('It opens your private data when you forget your password. A new code replaces the old one.'), row({ ic: 'key', color: 'orange', title: tr('Make a new recovery code'), run: () => confirm(tr('Make a new recovery code?'), tr('The old one stops working.'), tr('New code'), async () => { await vault.newRecovery(api); setTimeout(showRecoveryCode, 50); }, false) })))];
  if (vault.state === 'none') { const p = pass(); return [...top, h('div', { cls: 'narrow stack' }, about, card(field(tr('Your password'), p), problem, action(tr('Encrypt now'), async () => { if (!p.value) return p.focus(); await check(p); vault.password = p.value; await vault.ready(api); again(); }, { cls: 'wide', fail: wrong })))]; }
  const c = h('input', { cls: 'mono', autocapitalize: 'characters', autocomplete: 'off', placeholder: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX' }), p = pass();
  return [...top, h('div', { cls: 'narrow stack' }, about, card(h('h2', null, tr('Open with the recovery code')), note(tr('Your password was reset, so it no longer opens the encrypted names and notes.')), field(tr('Recovery code'), c), field(tr('Your password'), p), problem, action(tr('Open'), async () => { if (!c.value.trim() || !p.value) return; await check(p); if (await vault.recover(api, c.value, p.value)) again(); else problem.replaceChildren(errorBar(tr('This recovery code is wrong.'))); }, { cls: 'wide', fail: wrong })),
    h('button', { cls: 'link', onclick: () => { const q = pass(), bad = h('div'), d = dialog(tr('Start again without the code?'), h('p', null, tr('The old names and notes can never be read again, by nobody. You give your employees their names again. Everything else stays.')), field(tr('Your password'), q), bad, action(tr('Start again'), async () => { if (!q.value) return q.focus(); await check(q); await vault.create(api, q.value, true); d.close(); again(); }, { cls: 'wide danger', fail: (e) => bad.replaceChildren(errorBar(e.status === 400 ? tr('Wrong password.') : e)) })); } }, tr('I no longer have the code')))];
}

async function schedulePage(api, v) {
  const rows = await api.rows('recognition_schedules', { select: 'weekday,start_time,end_time', location_id: 'eq.' + v.id, camera_id: 'is.null', order: 'weekday.asc' });
  let on = v.recognition_enabled, always = rows.length === 0;
  const days = [0, 1, 2, 3, 4, 5, 6].map((i) => { const r = rows.find((x) => x.weekday === i); return { on: always || !!r, start: r?.start_time.slice(0, 5) ?? '08:00', end: r?.end_time.slice(0, 5) ?? '23:00' }; }), box = h('div', { cls: 'stack' });
  const draw = () => {
    const time = (d, k) => h('input', { type: 'time', value: d[k], disabled: !d.on, 'aria-label': k === 'start' ? tr('Start time') : tr('End time'), onchange: (e) => { d[k] = e.target.value || d[k]; } });
    const b = action(tr('Save'), async () => { await api.rpc('set_recognition_schedule', { p_location: v.id, p_enabled: on, p_days: always ? null : days.map((d, i) => ({ weekday: i, start: d.start, end: d.end, on: d.on })).filter((d) => d.on).map(({ on: _, ...d }) => d) }); toast(tr('Saved.'), { color: 'green' }); }, { cls: 'wide' });
    b.disabled = on && !always && !days.some((d) => d.on);
    box.replaceChildren(...[group(null, tr('Cameras stay connected. Outside these hours nothing is analysed and no activities are created.'), toggle(tr('Recognition'), on, (x) => { on = x; draw(); })), on && h('div', { cls: 'rows' }, toggle(tr('All day, every day'), always, (x) => { always = x; draw(); })),
      on && !always && group(tr('Active days'), tr('An end time before the start time runs past midnight.'), days.map((d, i) => h('div', { cls: 'day' }, toggle(fmt.weekday(i), d.on, (x) => { d.on = x; draw(); }), h('span', null, time(d, 'start'), ' – ', time(d, 'end'))))), b].filter(Boolean));
  };
  draw(); return [back('settings', tr('Settings')), head(tr('Recognition hours'), v.name), box];
}

async function workersPage(api, venues, current, from) {
  const hidden = tr('Encrypted'), clear = async (list, k) => Promise.all(list.map(async (x) => ({ ...x, email: x.email && (await vault.read(x.email) ?? hidden), [k]: await vault.read(x[k]) ?? hidden, unread: isSealed(x[k]) && await vault.read(x[k]) === null })));
  const [invites, workers] = await Promise.all([api.rows('join_codes', { select: 'id,label,email,location_ids,permissions,expires_at', owner_id: 'eq.' + api.owner, revoked_at: 'is.null', uses: 'eq.0', expires_at: 'gt.' + new Date().toISOString(), order: 'created_at.desc' }).then((l) => clear(l, 'label')), api.rpc('owner_list_workers').then((l) => clear(l, 'display_name'))]);
  const rename = (w) => { const n = h('input', { value: w.unread ? '' : w.display_name, maxlength: 80 }), d = dialog(tr('Change name'), field(tr('Name'), n), action(tr('Save'), async () => { if (!n.value.trim()) return n.focus(); await api.rpc('seal_my_texts', { p: [{ kind: 'employee', id: w.employee_id, text: await seal(vault.key.pub, n.value.trim()) }] }); d.close(); again(); }, { cls: 'wide' })); n.focus(); };
  const nameOf = (x) => venues.find((v) => v.id === x)?.name ?? '—', again = () => go('workers' + (from ? '/' + from : '')), checks = (set) => PERMISSIONS.map((p) => toggle(permissionName(p), set.has(p), (on) => on ? set.add(p) : set.delete(p)));
  const invite = (w) => {
    const places = new Set([w?.location_id ?? current]), rights = new Set(w?.permissions ?? ['activities.view']), name = h('input', { maxlength: 80, autocomplete: 'off', value: w?.display_name ?? '' }), email = h('input', { type: 'email', maxlength: 200, autocomplete: 'off', autocapitalize: 'off', value: w?.email ?? '' }), days = select([1, 3, 7, 14, 30].map((n) => [n, n === 1 ? tr('1 day') : tr('%d days', n)]), 7), problem = h('div');
    const d = dialog(tr('Invite employee'), field(tr('Name'), name), field(tr('Email'), email, tr('Only this email can use the code.')), group(tr('Venue access'), null, venues.map((v) => toggle(v.name, places.has(v.id), (on) => on ? places.add(v.id) : places.delete(v.id)))), group(tr('Worker permissions'), null, checks(rights)), field(tr('Code expires after'), days), problem,
      action(tr('Create code'), async () => {
        const who = name.value.trim(), to = email.value.trim().toLowerCase(); if (!who) return name.focus(); if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to)) return email.focus();
        if (!places.size || !rights.size) { problem.replaceChildren(errorBar(tr('Choose at least one venue and one permission.'))); return; }
        const r = await api.fn('join-code-create', { name: who, email: to, locationIds: [...places], permissions: [...rights], expiresAt: new Date(Date.now() + days.value * 86400e3).toISOString() }); d.close(); again();
        const text = `Gastro Smart\n\n${tr('Open the app or this page, press “I have a code” and enter:')}\n${location.origin}\n\n${tr('Email')}: ${to}\n${tr('Code')}: ${r.code}`, line = (k, v, cls) => h('div', { cls: 'fact' }, h('span', null, k), h('b', { cls }, v));
        const b = h('button', { cls: 'button wide', onclick: async () => { if (navigator.share) try { await navigator.share({ text }); return; } catch { /* copied instead */ } copy(text); b.lastChild.textContent = tr('Copied'); } }, icon('copy'), h('span', null, tr('Send to the employee')));
        setTimeout(() => dialog(tr('Invitation for %@', who), card(line(tr('Name'), who), line(tr('Email'), to)), h('p', { cls: 'code' }, r.code), note(tr('The code is shown only once. It works once, only with this email.')), b), 50);
      }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e)) }));
    if (!w) name.focus();
  };
  return [from ? back(`venue/${from}/access`, tr('Manage access')) : back('settings', tr('Settings')), head(tr('Employees'), null, h('button', { cls: 'button small', onclick: () => invite() }, icon('plus'), tr('Invite employee'))), vault.state === 'locked' && h('a', { cls: 'feature orange', href: '#/private' }, icon('lock'), h('span', { cls: 'grow' }, h('b', null, tr('Names are locked')), h('small', null, tr('Open them with your recovery code'))), icon('right', 'chev')),
    group(tr('Active invitations'), null, invites.length ? invites.map((i) => row({ title: i.label, sub: [i.email, i.location_ids.map(nameOf).join(', '), tr('Expires %@', fmt.day(i.expires_at))].filter(Boolean).join(' · '), end: action(tr('Revoke'), async () => { await api.fn('join-code-revoke', { id: i.id }); toast(tr('Invitation revoked')); again(); }, { cls: 'small quiet red' }) })) : note(tr('No active invitations.'))),
    group(tr('Team members'), null, workers.length ? workers.map((w) => h('div', { cls: 'row' }, h('span', { cls: 'grow' }, h('span', null, w.display_name), h('small', { cls: w.email ? '' : 'orange' }, w.email ?? tr('No email yet. Invite this person again, so they can sign in.')), h('small', null, nameOf(w.location_id)), h('small', null, (w.permissions ?? []).map(permissionName).join(' · '))), h('span', { cls: 'end' }, pill(w.active ? tr('Active') : tr('Access removed'), w.active ? 'green' : ''), h('span', { cls: 'buttons' }, vault.state === 'open' && h('button', { cls: 'link', onclick: () => rename(w) }, tr('Change name')),
      w.active && w.email && w.email !== hidden && h('button', { cls: 'link', onclick: () => invite(w) }, tr('New code')), w.active && h('button', { cls: 'link', onclick: () => { const set = new Set(w.permissions ?? []), d = dialog(w.display_name, h('div', { cls: 'rows' }, checks(set)), note(tr('The worker signs in again after a change.')), action(tr('Save'), async () => { await api.rpc('owner_update_worker_permissions', { p_employee_id: w.employee_id, p_location_id: w.location_id, p_permissions: [...set].sort() }); d.close(); again(); }, { cls: 'wide' })); } }, tr('Change permissions')),
      h('button', { cls: 'link ' + (w.active ? 'red' : ''), onclick: () => confirm(w.active ? tr('Remove access') : tr('Restore access'), w.display_name, w.active ? tr('Remove access') : tr('Restore access'), async () => { await api.rpc('owner_set_worker_active', { p_employee_id: w.employee_id, p_active: !w.active }); again(); }, w.active) }, w.active ? tr('Remove access') : tr('Restore access')))))) : note(tr('No workers yet.')))];
}
