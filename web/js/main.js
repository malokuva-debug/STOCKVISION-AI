// Decides what a person sees: sign-in, a new password, or the screens of their role. The server decides what they may do.
import { action, Api, ApiError, applyLanguage, auth, card, dialog, empty, errorBar, field, h, icon, LANGUAGES, lang, logo, message, note, publicFn, select, setLanguage, spinner, store, tr } from './core.js';
import { adminApp } from './admin.js';
import { employeeApp } from './employee.js';
import { ownerApp, passwordForm, showRecoveryCode, venueGate } from './owner.js';
import { vault } from './vault.js';

const root = document.getElementById('app');
let shell = null, drawn = 0;
const signOut = () => { store.set('employee', null, sessionStorage); auth.signOut(); location.hash = ''; start(); };
const page = (...k) => root.replaceChildren(h('main', { cls: 'gate small' }, ...k));
const languages = () => h('div', { cls: 'between' }, logo(), select(LANGUAGES, lang(), (c) => { setLanguage(c); location.reload(); }));

async function start() {
  const mine = ++drawn; shell?.stop(); shell = null; document.querySelectorAll('dialog').forEach((d) => d.close()); applyLanguage();
  const link = /^#\/link\?(.*)$/.exec(location.hash); if (link) return openLink(new URLSearchParams(link[1]));
  const employee = store.get('employee', sessionStorage); if (employee && employee.until > Date.now()) { shell = employeeApp(root, employee, signOut); return; }
  if (!auth.session) return login();
  page(logo(), spinner());
  let account;
  try { account = await new Api().rpc('my_account'); }
  catch (e) { if (mine !== drawn) return; if (e instanceof ApiError && e.status === 401) { signOut(); return; } page(logo(), errorBar(e, start), h('button', { cls: 'button quiet', onclick: signOut }, tr('Sign out'))); return; }
  if (mine !== drawn) return;
  if (store.get('choosePassword') || account.must_change_password || account.role === 'super_admin' || account.status !== 'active') vault.password = null;
  if (store.get('choosePassword') || account.must_change_password) {
    page(languages(), h('h1', null, account.invited ? tr('Create your password') : tr('Choose a new password')), h('p', null, account.invited ? tr('Welcome! Create the password you will sign in with.') : tr('Choose your own password to continue.')), card(passwordForm(async (password) => { vault.password = password; store.set('choosePassword', null); location.hash = ''; start(); }, tr('Save'))), h('button', { cls: 'link', onclick: signOut }, tr('Sign out')));
  } else if (account.role === 'super_admin') shell = adminApp(root, signOut);
  else if (account.status !== 'active') page(logo(), empty('lock', account.status === 'pending' ? tr('Your account is being activated') : tr('Your account is paused'), account.status === 'pending' ? tr('Gastro Smart has to approve your account. You can come back later.') : tr('Contact Gastro Smart to switch it on again. Your data is kept.')), h('button', { cls: 'button wide', onclick: start }, tr('Check again')), h('button', { cls: 'button quiet wide', onclick: signOut }, tr('Sign out')));
  else {
    // Personal data is opened with the password of this sign-in. Without it everything else still works.
    try { await vault.ready(new Api()); } catch (e) { console.warn('private data:', e.message); }
    if (mine !== drawn) return;
    openOwner(account); if (vault.code) showRecoveryCode();
  }
}
function openOwner(account) {
  if (store.get('venue', sessionStorage)) shell = ownerApp(root, account, () => { store.set('venue', null, sessionStorage); location.hash = ''; start(); }, signOut);
  else venueGate(root, () => { location.hash = '/dashboard'; start(); }, signOut);
}

/** From an email. The token is taken out of the address bar at once and only used when the person presses the button. */
function openLink(q) {
  const token = q.get('t') ?? '', kind = q.get('k'), l = q.get('l');
  history.replaceState(null, '', location.pathname);
  if (!store.get('language') && LANGUAGES.some(([c]) => c === l)) setLanguage(l);
  if (!/^[A-Za-z0-9_-]{20,200}$/.test(token) || !['invite', 'recovery'].includes(kind)) { start(); return; }
  const problem = h('div'), phone = /iPhone|iPad|iPod/.test(navigator.userAgent);
  page(languages(), h('h1', null, kind === 'invite' ? tr('Create your password') : tr('Choose a new password')), problem,
    action(phone ? tr('Continue in the browser') : tr('Continue'), async () => { store.set('employee', null, sessionStorage); auth.signOut(); await auth.useLink(kind, token); start(); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError && e.status < 500 ? tr('This link was already used or has expired. Ask for a new one.') : e)) }),
    phone && h('a', { cls: 'button quiet wide', href: `stockvision://account?t=${token}&k=${kind}&l=${lang()}` }, tr('Open in the app')));
}

function login() {
  const email = h('input', { type: 'email', autocomplete: 'username', autocapitalize: 'off', required: true }), pass = h('input', { type: 'password', autocomplete: 'current-password', required: true }), problem = h('div'), known = store.get('workerVenues') ?? [];
  const b = action(tr('Sign in'), async () => { if (!email.value.includes('@') || !pass.value) return; await auth.signIn(email.value.trim(), pass.value); vault.password = pass.value; store.set('venue', null, sessionStorage); location.hash = ''; start(); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError && e.status === 400 ? tr('Wrong email or password.') : e)) });
  page(h('div', { cls: 'between' }, h('span'), select(LANGUAGES, lang(), (c) => { setLanguage(c); location.reload(); })), h('div', { cls: 'welcome' }, logo(true), h('p', null, tr('Your venues, cameras and sales in one place.'))),
    h('form', { cls: 'card', onsubmit: (e) => { e.preventDefault(); b.click(); } }, field(tr('Email'), email), field(tr('Password'), pass), problem, b, h('button', { type: 'submit', cls: 'hidden' }), h('div', { cls: 'between' }, h('button', { type: 'button', cls: 'link', onclick: () => forgot(email.value) }, tr('Forgot password?')), h('button', { type: 'button', cls: 'link', onclick: () => code(email.value) }, tr('I have a code')))),
    card(h('h2', null, tr('Employees')), h('div', { cls: 'buttons' }, known.length > 0 && h('button', { cls: 'button quiet', onclick: () => pin(known) }, tr('Employee sign-in')), h('button', { cls: 'button quiet', onclick: join }, tr('I have a join code')))));
}
function forgot(value) {
  const email = h('input', { type: 'email', value }), problem = h('div');
  const d = dialog(tr('Forgot password?'), h('p', null, tr('You get an email to choose a new password.')), field(tr('Email'), email), problem, action(tr('Send email'), async (b) => { if (!email.value.includes('@')) return; await auth.forgot(email.value.trim().toLowerCase()); problem.replaceChildren(h('p', { cls: 'green' }, tr('If this email has an account, a message is on its way.'))); b.replaceWith(h('button', { cls: 'button wide', onclick: () => d.close() }, tr('OK'))); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError ? tr('The email could not be sent. Contact Gastro Smart.') : e)) }));
}
function code(value) {
  const email = h('input', { type: 'email', value }), digits = h('input', { inputmode: 'numeric', autocomplete: 'one-time-code', cls: 'mono' }), problem = h('div');
  dialog(tr('I have a code'), field(tr('Email'), email), field(tr('Code'), digits), problem, action(tr('Continue'), async () => {
    const t = digits.value.replace(/\D/g, ''), who = { email: email.value.trim().toLowerCase(), token: t }; if (t.length < 6 || !who.email.includes('@')) return;
    try { await auth.verify({ type: 'invite', ...who }); } catch (e) { if (!(e instanceof ApiError) || e.status >= 500 || e.status === 429) throw e; await auth.verify({ type: 'recovery', ...who }); }       // the same field takes both kinds
    start();
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError && e.status === 429 ? tr('Too many wrong attempts. Try again later.') : e instanceof ApiError && e.status < 500 ? tr('This code is wrong or no longer valid.') : e)) }));
}

const pinMessage = (e) => !(e instanceof ApiError) ? e : e.status === 400 || e.status === 401 ? tr('Wrong PIN.') : e.status === 403 ? tr('Employee sign-in is switched off for this venue. Ask the owner.') : e.status === 429 ? tr('Too many wrong attempts. Try again later.') : e.status === 503 || e.status === 404 ? tr('Worker sign-in is not switched on yet. The owner has to finish the server setup.') : e;
async function employeeSignIn(venue, value) {
  let device = store.get('device'); if (!device) { device = crypto.randomUUID(); store.set('device', device); }
  const r = await publicFn('employee-pin-login', { locationId: venue, pin: value, deviceId: device });
  // sessionStorage: on a shared computer the sign-in ends with the browser
  store.set('employee', { token: r.token, until: Date.now() + r.expiresInSeconds * 1000, location: r.location, permissions: r.permissions, employee: r.employee && { ...r.employee, name: r.employee.name ?? store.get('workerNames')?.[r.employee.id] ?? null } }, sessionStorage); location.hash = ''; start();
}
const pinInput = (o) => h('input', { type: 'password', inputmode: 'numeric', maxlength: 8, autocomplete: 'off', ...o });
function pin(known) {
  const venue = select(known.map((v) => [v.id, v.name]), known[0].id), p = pinInput(), problem = h('div');
  dialog(tr('Employee sign-in'), field(tr('Venue'), venue), field(tr('Your PIN (4 to 8 digits)'), p), problem, action(tr('Sign in'), async () => { if (/^\d{4,8}$/.test(p.value)) await employeeSignIn(venue.value, p.value); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(pinMessage(e))) }));
}
function join() {
  const c = h('input', { cls: 'mono', autocapitalize: 'characters', autocomplete: 'off' }), name = h('input', { maxlength: 80, autocomplete: 'name' }), one = pinInput(), two = pinInput(), problem = h('div');
  dialog(tr('Join a team'), field(tr('Join code'), c, tr('The owner of the venue sends you this code.')), field(tr('Your name'), name), field(tr('Your PIN (4 to 8 digits)'), one), field(tr('Repeat the PIN'), two, tr('You sign in with this PIN from now on.')), problem, action(tr('Join'), async () => {
    if (!c.value.trim() || !name.value.trim() || !/^\d{4,8}$/.test(one.value)) return; if (one.value !== two.value) { problem.replaceChildren(errorBar(tr('The PINs do not match. Start again.'))); return; }
    let r; try { r = await publicFn('join-code-redeem', { code: c.value, displayName: name.value.trim(), pin: one.value }); }
    catch (e) { const t = { 401: tr('This code is wrong, expired or already used. Ask the owner for a new one.'), 400: tr('This PIN is too easy to guess. Choose another one.'), 409: tr('This PIN is already used at this venue. Choose another one.') }[e.status]; problem.replaceChildren(errorBar(t ?? pinMessage(e))); return; }
    store.set('workerNames', { ...store.get('workerNames'), ...Object.fromEntries((r.employeeIds ?? []).map((id) => [id, name.value.trim()])) });       // the server keeps it encrypted for the owner
    const ids = new Set(r.venues.map((v) => v.id)); store.set('workerVenues', [...(store.get('workerVenues') ?? []).filter((v) => !ids.has(v.id)), ...r.venues]);
    await employeeSignIn(r.venues[0].id, one.value);
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(pinMessage(e))) }));
}

addEventListener('sv-signed-out', () => { store.set('venue', null, sessionStorage); start(); });
addEventListener('storage', (e) => { if (e.key === 'sv.session' && !e.newValue !== !e.oldValue) location.reload(); });       // signed in or out in another tab
addEventListener('hashchange', () => { if (location.hash.startsWith('#/link?')) start(); });
start();
