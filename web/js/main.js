// Decides what a person sees: sign-in, a new password, or the screens of their role. The server decides what they may do.
import { keepUp, onTap, switchOff } from './push.js';
import { action, Api, ApiError, applyLanguage, auth, card, dialog, empty, errorBar, field, h, icon, LANGUAGES, lang, logo, message, note, publicFn, select, setLanguage, spinner, store, tr } from './core.js';
import { adminApp } from './admin.js';
import { employeeApp } from './employee.js';
import { ownerApp, passwordForm, showRecoveryCode, venueGate } from './owner.js';
import { vault } from './vault.js';

const root = document.getElementById('app');
let shell = null, drawn = 0;
const signOut = async () => { if (auth.session) await Promise.race([switchOff(new Api()).catch(() => {}), new Promise((r) => setTimeout(r, 3000))]);          // this device gets nothing more
  store.set('employee', null, sessionStorage); auth.signOut(); location.hash = ''; start(); };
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
    keepUp(new Api()).catch((e) => console.warn('push:', e.message));          // before a venue is open: the language and address of this device
    openOwner(account); if (vault.code) showRecoveryCode();
  }
}
function openOwner(account) {
  if (store.get('venue', sessionStorage)) shell = ownerApp(root, account, () => { store.set('venue', null, sessionStorage); location.hash = ''; start(); }, signOut);
  else venueGate(root, () => { if (!/^#\/(activity\/|notifications|camera)/.test(location.hash)) location.hash = '/dashboard'; start(); }, signOut);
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

// One form for everyone: a business owner has a password, an employee a PIN of 4 to 8 digits.
function login() {
  const email = h('input', { type: 'email', autocomplete: 'username', autocapitalize: 'off', required: true }), pass = h('input', { type: 'password', autocomplete: 'current-password', required: true }), problem = h('div');
  const b = action(tr('Sign in'), async () => {
    const who = email.value.trim(), secret = pass.value; if (!who.includes('@') || !secret) return;
    let worker = null; if (isPin(secret)) try { await employeeSignIn(who, secret); return; } catch (e) { if (!(e instanceof ApiError) || ![400, 401, 429].includes(e.status)) { problem.replaceChildren(errorBar(pinMessage(e))); return; } worker = e; }
    try { await auth.signIn(who, secret); } catch (e) { if (worker && e instanceof ApiError && e.status === 400) { problem.replaceChildren(errorBar(pinMessage(worker))); return; } throw e; }
    vault.password = secret; store.set('venue', null, sessionStorage); location.hash = ''; start();
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError && e.status === 400 ? tr('Wrong email or password.') : e)) });
  page(h('div', { cls: 'between' }, h('span'), select(LANGUAGES, lang(), (c) => { setLanguage(c); location.reload(); })), h('div', { cls: 'welcome' }, logo(true), h('p', null, tr('Your venues, cameras and sales in one place.'))),
    h('form', { cls: 'card', onsubmit: (e) => { e.preventDefault(); b.click(); } }, field(tr('Email'), email), field(tr('Password or PIN'), pass), problem, b, h('button', { type: 'submit', cls: 'hidden' }), h('div', { cls: 'between' }, h('button', { type: 'button', cls: 'link', onclick: () => forgot(email.value) }, tr('Forgot password?')), h('button', { type: 'button', cls: 'link', onclick: () => code(email.value) }, tr('I have a code')))));
}
function forgot(value) {
  const email = h('input', { type: 'email', value }), problem = h('div');
  const d = dialog(tr('Forgot password?'), h('p', null, tr('You get an email to choose a new password.')), note(tr('Employees: ask the owner for a new code.')), field(tr('Email'), email), problem, action(tr('Send email'), async (b) => { if (!email.value.includes('@')) return; await auth.forgot(email.value.trim().toLowerCase()); problem.replaceChildren(h('p', { cls: 'green' }, tr('If this email has an account, a message is on its way.'))); b.replaceWith(h('button', { cls: 'button wide', onclick: () => d.close() }, tr('OK'))); }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError ? tr('The email could not be sent. Contact Gastro Smart.') : e)) }));
}
// Email and code decide where it goes: digits are for a new business owner, letters and digits for an employee.
function code(value) {
  const email = h('input', { type: 'email', value, autocapitalize: 'off' }), typed = h('input', { autocomplete: 'one-time-code', autocapitalize: 'characters', spellcheck: 'false', maxlength: 40, cls: 'mono' }), problem = h('div');
  const d = dialog(tr('I have a code'), h('p', null, tr('Enter the email you were invited with and the code you were given.')), field(tr('Email'), email), field(tr('Code'), typed), problem, action(tr('Continue'), async () => {
    const t = typed.value.replace(/[\s-]/g, '').toUpperCase(), who = email.value.trim().toLowerCase(); if (t.length < 6 || !who.includes('@')) return;
    if (/[a-z]/i.test(t)) { const r = await publicFn('join-code-redeem', { email: who, code: t }); d.close(); join(who, t, r.venues); return; }
    try { await auth.verify({ type: 'invite', email: who, token: t }); } catch (e) { if (!(e instanceof ApiError) || e.status >= 500 || e.status === 429) throw e; await auth.verify({ type: 'recovery', email: who, token: t }); }       // the same field takes both kinds
    start();
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e instanceof ApiError && e.status === 403 && /workers/.test(e.message) ? pinMessage(e) : e instanceof ApiError && e.status === 429 ? tr('Too many wrong attempts. Try again later.') : e instanceof ApiError && e.status < 500 ? tr('This code does not fit this email, or it is no longer valid.') : e)) }));
}
const isPin = (t) => /^\d{4,8}$/.test(t);
const pinMessage = (e) => !(e instanceof ApiError) ? e : e.status === 400 || e.status === 401 ? tr('Wrong email or PIN.') : e.status === 403 ? tr('Employee sign-in is switched off for this venue. Ask the owner.') : e.status === 429 ? tr('Too many wrong attempts. Try again later.') : e.status === 503 || e.status === 404 ? tr('Worker sign-in is not switched on yet. The owner has to finish the server setup.') : e;
async function employeeSignIn(email, pin, venue) {
  const r = await publicFn('employee-pin-login', { email, pin, ...(venue ? { locationId: venue } : {}) });
  if (r.venues) {        // works at more than one: only these are shown, and only after the right PIN
    const problem = h('div'); dialog(tr('Where do you work today?'), problem, r.venues.map((v) => action(v.name, () => employeeSignIn(email, pin, v.id), { cls: 'wide quiet', fail: (e) => problem.replaceChildren(errorBar(pinMessage(e))) }))); return;
  }
  // sessionStorage: on a shared computer the sign-in ends with the browser
  store.set('employee', { token: r.token, until: Date.now() + r.expiresInSeconds * 1000, email: email.toLowerCase(), location: r.location, permissions: r.permissions, employee: r.employee }, sessionStorage); location.hash = ''; start();
}
function join(email, code, venues) {
  const pin = () => h('input', { type: 'password', inputmode: 'numeric', maxlength: 8, autocomplete: 'new-password' }), one = pin(), two = pin(), problem = h('div');
  dialog(tr('Welcome to the team'), card(h('div', { cls: 'with' }, icon('venue', 'blue'), h('b', null, venues.map((v) => v.name).join(', '))), h('small', null, email)), field(tr('Choose a PIN (4 to 8 digits)'), one), field(tr('Repeat the PIN'), two, tr('From now on you sign in with your email and this PIN.')), problem, action(tr('Join'), async () => {
    if (!isPin(one.value)) return one.focus(); if (one.value !== two.value) { problem.replaceChildren(errorBar(tr('The PINs do not match. Start again.'))); return; }
    try { await publicFn('join-code-redeem', { email, code, pin: one.value }); }
    catch (e) { problem.replaceChildren(errorBar({ 401: tr('This code does not fit this email, or it is no longer valid.'), 400: tr('This PIN is too easy to guess. Choose another one.') }[e.status] ?? pinMessage(e))); return; }
    await employeeSignIn(email, one.value, venues.length === 1 ? venues[0].id : undefined);
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(pinMessage(e))) }));
  one.focus();
}
// earlier versions remembered venues on this device, visible to whoever came next
for (const k of ['workerVenues', 'workerNames', 'device']) store.set(k, null);

addEventListener('sv-signed-out', () => { store.set('venue', null, sessionStorage); start(); });
addEventListener('storage', (e) => { if (e.key === 'sv.session' && !e.newValue !== !e.oldValue) location.reload(); });       // signed in or out in another tab
addEventListener('hashchange', () => { if (location.hash.startsWith('#/link?')) start(); });
start();
onTap((hash) => { location.hash = hash; });
