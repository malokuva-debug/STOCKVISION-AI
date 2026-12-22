// Super Admin, for the STOCKVISION GO team only. In English on purpose, like in the app. The server refuses every call here for anyone else.
import { action, Api, auth, back, card, confirm, copy, dialog, empty, englishOnly, errorBar, field, fmt, go, group, h, head, icon, message, myZone, note, pill, row, select, shell, store, timezones, toast, toggle } from './core.js';
import { passwordForm, productsPage } from './owner.js';

const NAMES = { en: 'English', sq: 'Albanian', de: 'German', fr: 'French', es: 'Spanish', it: 'Italian', tr: 'Turkish', pt: 'Portuguese', ar: 'Arabic', ru: 'Russian', zh: 'Chinese' }, LANGS = Object.entries(NAMES);
const SERVICES = [['cameras', 'Venue cameras', 'DVR / IP cameras through the recorder box'], ['recognition', 'AI recognition', 'Activities and automatic sales'], ['recordings', 'Recordings', 'Event video, kept 48 hours'], ['workers', 'Employees', 'Join codes and employee sign-in']];
const mailProblem = (r) => ({ not_set_up: 'No email sender is set up yet. Open Account → Email sender.', login: 'The mail server refused the user name or password. Some providers need an app password.', connection: 'The mail server cannot be reached. Check the server name, port and encryption. Ports 25 and 587 are blocked.', sender: 'The mail server does not allow this sender address. It has to belong to the domain of the SMTP user.', account: 'The mail provider does not send for this account yet. Test accounts only reach a few recipients: get the account approved or choose a plan there.', recipient: 'The mail server refused the recipient. On a trial account it often only sends to your own sign-up address.', interrupted: 'Interrupted, it may have arrived.' })[r] ?? 'The mail server refused the email. Check that the sender address belongs to the account.';
const mailText = (e) => e.status === 502 ? mailProblem(e.message) + (e.said ? ` (${e.said})` : '') : message(e);
const state = (s) => s.state === 'active' ? (s.open_amount > 0 ? 'To collect' : 'Active') : s.state === 'unpaid' ? 'Overdue, closed' : s.state === 'disabled' ? 'Switched off' : s.state === 'ended' ? 'Ended' : 'Not started';
const color = (s) => s.state === 'active' ? (s.open_amount > 0 ? 'orange' : 'green') : s.state === 'none' ? '' : 'red';
const cameraText = (c) => c.online ? 'Online' : !c.has_address ? 'No link yet' : !c.gateway_id ? 'Waiting for a recorder box' : c.last_error === 'NO_PICTURES' ? 'Offline: no pictures arrive' : c.last_error === 'STREAM_ENDED' ? 'Offline: the stream ended. Check link and password' : c.last_error === 'STREAM_START_FAILED' ? 'Offline: could not start' : c.state === 'unconfigured' ? 'Waiting for the box' : c.state;
const cap = (s) => s.slice(0, 1).toUpperCase() + s.slice(1), input = (o = {}) => h('input', o), n0 = (v) => Math.round(v * 100) + '%';

/** Shown once and never again. */
function secret(title, text, rows) {
  dialog(title, h('p', { cls: 'orange' }, 'Shown only once. Copy it before you close this.'), h('p', null, text), rows.map(([k, v]) => { const b = h('button', { cls: 'button small quiet', onclick: () => { copy(v); b.textContent = 'Copied'; } }, 'Copy'); return h('div', { cls: 'row boxed' }, h('span', { cls: 'grow' }, h('small', null, k), h('span', { cls: 'mono' }, v)), b); }));
}

export function adminApp(root, signOut) {
  englishOnly(true);
  const api = new Api(), fn = (body) => api.fn('platform-admin', body), tenant = (id) => api.rpc('admin_tenant', { p_owner: id });

  // ----- invitation: sent by email, or a link and a code to pass on -----
  function inviteCard(owner, email, language, first) {
    const box = h('section', { cls: 'card' });
    const again = (byHand) => action(byHand ? 'Get a link' : 'Send again', async () => draw(await fn({ action: 'invite_again', ownerId: owner, byHand })), { cls: 'quiet', fail: (e) => toast(e.status === 409 ? 'The customer has already accepted.' : message(e)) });
    const draw = (r) => {
      if (r?.code && r.link && !r.emailed) {
        const text = `STOCKVISION GO\n\n${r.link}\n\nEmail: ${email}\nCode: ${r.code}`, b = h('button', { cls: 'button', onclick: async () => { if (navigator.share) try { await navigator.share({ text }); return; } catch { /* copied instead */ } copy(text); b.textContent = 'Copied'; } }, 'Share link and code');
        box.replaceChildren(...[r.reason && h('p', { cls: 'orange' }, mailProblem(r.reason) + (r.said ? ` (${r.said})` : '')), h('h2', null, 'Pass this on to the customer'), note('The link works for 7 days, the code for 24 hours, both once.'), h('p', { cls: 'code' }, r.code), h('p', { cls: 'mono' }, r.link), h('div', { cls: 'buttons' }, b, again(false))].filter(Boolean));
      } else box.replaceChildren(h('h2', null, r?.emailed ? `Email sent to ${email}` : `Waiting for ${email}`), note(`In ${NAMES[language] ?? 'English'}. The customer opens the email, confirms and chooses a password.`), h('div', { cls: 'buttons' }, again(false), again(true)));
    };
    draw(first); return box;
  }

  // ----- cameras of a venue -----
  function cameraForm(v, c, done) {
    const name = input({ value: c?.name ?? '', maxlength: 80, placeholder: 'Counter' }), link = input({ cls: 'mono', placeholder: c?.has_address ? 'Unchanged' : 'rtsp://user:password@192.168.1.50:554/ch1', autocomplete: 'off', spellcheck: 'false', autocapitalize: 'off' }), problem = h('div');
    const box = v.gateways.length > 1 && select(v.gateways.map((g) => [g.id, g.name]), c?.gateway_id ?? v.gateways[0].id);
    const d = dialog(c ? 'Edit camera' : 'Add camera', field('Name', name), field('Camera link', link, c?.has_address ? 'Stored encrypted. Leave empty to keep it.' : 'Paste the link from the DVR or camera. 192.168… addresses are fine: the box is in the same network. It is stored encrypted and never shown again.'), box && field('Recorded by', box), problem,
      action('Save', async () => {
        const url = link.value.trim(); if (!name.value.trim()) return name.focus(); if (url ? !/^rtsps?:\/\/\S+$/i.test(url) : !c?.has_address) { problem.replaceChildren(errorBar('The link has to start with rtsp:// or rtsps://')); return; }
        await api.rpc('admin_save_camera', { p_location: v.id, p_name: name.value.trim(), p_kind: c?.kind ?? 'rtsp', p_gateway: (box ? box.value : c?.gateway_id ?? v.gateways[0]?.id) ?? null, p_url: url || null, p_id: c?.id ?? null }); d.close(); done();
      }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e)) }),
      c && action('Remove camera', async () => { d.close(); confirm('Remove camera', c.name, 'Remove', async () => { await api.rpc('admin_remove_camera', { p_id: c.id }); done(); }); }, { cls: 'quiet red' }));
  }
  const cameras = (v, done) => [group('1. Recorder box', 'The small computer next to the DVR. It reaches 192.168… cameras and keeps recording without internet. For power cuts, put cameras, DVR, network switch and this box on a UPS.',
    v.gateways.map((g) => row({ dot: g.online ? 'green' : 'red', title: g.name, sub: (g.online ? `Online · version ${g.version ?? '?'}` : g.last_seen_at ? `Offline, last seen ${fmt.ago(g.last_seen_at)}` : 'Never connected') + ` · ${g.id}`, end: h('button', { cls: 'round', 'aria-label': 'Delete ' + g.name, onclick: () => confirm('Delete this box?', 'Its token stops working at once and its cameras go offline.', 'Delete', async () => { await api.rpc('admin_delete_gateway', { p_id: g.id }); done(); }) }, icon('trash')) })),
    row({ ic: 'plus', title: 'Add recorder box', run: async () => { try { const g = await api.rpc('admin_create_gateway', { p_location: v.id, p_name: v.gateways.length ? `Box ${v.gateways.length + 1}` : 'Main box' }); done(); setTimeout(() => secret(`Recorder box for ${v.name}`, 'The installer on the box asks for both.', [['Gateway id', g.id], ['Token', g.token]]), 300); } catch (e) { toast(message(e)); } } })),
  group('2. Cameras', 'The link with its password is stored encrypted. It cannot be shown again, only replaced.', v.cameras.map((c) => row({ dot: c.online ? 'green' : c.state === 'unconfigured' ? 'gray' : 'red', title: c.name, sub: cameraText(c), run: () => cameraForm(v, c, done) })), row({ ic: 'plus', title: 'Paste a camera link', run: () => cameraForm(v, null, done) }))];

  const rules = (owner, r, custom, done) => {
    const x = { ...r }, slide = (t, k, min) => { const v = h('b', null, n0(x[k])), i = input({ type: 'range', min, max: 1, step: 0.01, value: x[k], oninput: () => { x[k] = Number(i.value); v.textContent = n0(x[k]); } }); return h('label', { cls: 'field' }, h('span', { cls: 'between' }, t, v), i); }, num = (t, k, min, max, f = 1) => { const i = input({ type: 'number', min, max, step: f === 1 ? 1 : 0.5, value: x[k] / f, onchange: () => { x[k] = Math.min(max, Math.max(min, Number(i.value) || min)) * f; i.value = x[k] / f; } }); return field(t, i); };
    return card(slide('Confirmed sale from', 'sale_confidence', 0.5), slide('Needs review from', 'review_confidence', 0.1), note('A sale is only recorded at or above the first value. Between the two, a person has to check.'), num('Seconds a full order must stay on the counter', 'stable_ms', 0.5, 60, 1000), h('div', { cls: 'two' }, num('Red after more than … times', 'repeat_limit', 1, 50), num('Within … hours', 'repeat_hours', 1, 48)),
      action('Save', async () => { if (x.review_confidence > x.sale_confidence) { toast('“Needs review” cannot be above “Confirmed sale”.'); return; } const { sale_confidence, review_confidence, stable_ms, repeat_limit, repeat_hours } = x; await api.rpc('admin_set_ai', { p_owner: owner, p_ai: { sale_confidence, review_confidence, stable_ms, repeat_limit, repeat_hours } }); toast('Saved. Used from the next detection on.', { color: 'green' }); done?.(); }, { cls: 'wide' }),
      owner && custom && action('Use the platform default', async () => { await api.rpc('admin_set_ai', { p_owner: owner, p_ai: null }); done?.(); }, { cls: 'quiet' }));
  };
  const noModel = () => card(h('div', { cls: 'with top' }, icon('box', 'orange'), h('div', null, h('b', null, 'No model available yet'), note('The cameras record, but they cannot find sales or suspicious activity until a trained model exists. The rules below are used from then on.'))));
  const products = async (vid, top, done) => productsPage(await api.rpc('admin_products', { p_location: vid }), null, { save: (n, p, id) => api.rpc('admin_save_product', { p_location: vid, p_name: n, p_price: p, p_id: id }), remove: (id) => api.rpc('admin_remove_product', { p_id: id }), again: done }, top, 'Products');

  // ----- a new customer, step by step; everything is saved at once, so it can be continued later -----
  const STEPS = ['Customer', 'Venue', 'Subscription', 'Cameras', 'AI', 'Products', 'Ready'];
  let lastInvite = null;
  async function setup(id, at) {
    if (!id || id === 'new') {
      const name = input({ maxlength: 80, placeholder: 'Café Central' }), email = input({ type: 'email', placeholder: 'name@example.com', autocapitalize: 'off' }), language = select(LANGS, 'en');
      return steps(0, null, [h('h1', null, 'Who is the customer?'), h('p', null, 'They get an email, confirm it, and choose their own password.'), field('Business name', name), field("Owner's email", email), field("Customer's language", language, 'Invitation, password emails and announcements are sent in this language.'),
        action('Send invitation', async () => { if (!name.value.trim()) return name.focus(); if (!/^\S+@\S+\.\S+$/.test(email.value.trim())) return email.focus(); const r = await fn({ action: 'create_tenant', name: name.value.trim(), email: email.value.trim(), language: language.value }); lastInvite = { ...r, email: email.value.trim(), language: language.value }; go(`setup/${r.id}/0`); }, { cls: 'wide', fail: (e) => toast(e.status === 409 ? 'This email already has an account.' : message(e)) })]);
    }
    const [t, b] = await Promise.all([tenant(id), api.rpc('admin_billing')]), v = t.venues[0], sub = v && b.venues.find((s) => s.location_id === v.id), on = sub?.state === 'active';
    const step = at !== undefined ? Number(at) : !v ? 1 : !on ? 2 : !v.cameras.length ? 3 : !v.products ? 5 : 6, next = () => go(`setup/${id}/${step + 1}`), again = () => go(`setup/${id}/${step}`), more = (l) => h('button', { cls: 'button wide', onclick: next }, l);
    if (!v && step > 1) return setup(id, 1);
    if (step === 0) return steps(0, t, [h('h1', null, 'Invitation'), h('p', null, `${t.name} can already create a password while you continue here.`), t.confirmed ? card(h('b', { cls: 'green' }, 'Accepted')) : inviteCard(id, t.email, t.language, lastInvite?.id === id ? lastInvite : null), more('Next')]);
    if (step === 1) {
      if (v) return steps(1, t, [h('h1', null, 'The venue'), card(h('b', null, v.name), v.address && note(v.address)), more('Next')]);
      const name = input({ value: t.name, maxlength: 120 }), address = input({ placeholder: 'Optional', maxlength: 200 }), zone = select(timezones(myZone()), myZone());
      return steps(1, t, [h('h1', null, 'The venue'), h('p', null, 'Every venue has its own cameras, prices and subscription. The owner can add more later.'), field('Name', name), field('Address', address), field('Time zone', zone), action('Create venue', async () => { if (!name.value.trim()) return name.focus(); await api.rpc('admin_create_venue', { p_owner: id, p_name: name.value.trim(), p_address: address.value, p_timezone: zone.value }); next(); }, { cls: 'wide' })]);
    }
    if (step === 2) {
      if (on) return steps(2, t, [h('h1', null, 'Subscription'), card(h('b', { cls: 'green' }, `${fmt.money(sub.monthly, sub.currency)} a month · ${sub.cameras} camera${sub.cameras === 1 ? '' : 's'}`), note('Runs until ' + fmt.day(sub.until))), more('Next')]);
      const s = b.settings, many = input({ type: 'number', min: 1, max: 50, value: 1, oninput: () => { sum.textContent = fmt.money(s.base + Math.max(0, (Number(many.value) || 1) - s.included) * s.camera, s.currency); } }), sum = h('span', { cls: 'big' }, fmt.money(s.base, s.currency));
      const start = (what) => async () => { const n = Math.min(50, Math.max(1, Math.trunc(Number(many.value)) || 1)); await api.rpc('admin_subscription', { p_location: v.id, p_action: what, p_value: what === 'gift' ? 1 : null }); if (n > 1) await api.rpc('admin_subscription', { p_location: v.id, p_action: 'cameras', p_value: n }); again(); };
      return steps(2, t, [h('h1', null, 'Subscription'), h('p', null, 'Paid in cash every month. Without it the venue stays closed.'), card(sum, note('a month, everything included'), field('Cameras', many)), action(`Start now, cash within ${s.grace_days} days`, start('start'), { cls: 'wide' }), action('Give the first month free', start('gift'), { cls: 'quiet wide' }), h('button', { cls: 'link', onclick: next }, 'Skip for now')]);
    }
    if (step === 3) return steps(3, t, [h('h1', null, 'Connect the cameras'), h('p', null, 'First the recorder box at the venue, then the link of every camera. You can skip this and do it on site.'), ...cameras(v, again), more(v.cameras.length ? 'Next' : 'Skip for now')]);
    if (step === 4) return steps(4, t, [h('h1', null, 'AI recognition'), noModel(), rules(id, t.ai, t.ai_custom, again), more('Next')]);
    if (step === 5) return steps(5, t, [...await products(v.id, h('p', null, 'Name and price. The owner can add or change them later, so you can skip this.'), again), more(v.products ? 'Next' : 'Skip for now')]);
    const check = (ok, yes, no) => h('div', { cls: 'row' }, icon(ok ? 'check' : 'clock', ok ? 'green' : 'orange'), h('span', { cls: 'grow' }, ok ? yes : no));
    return steps(6, t, [h('h1', null, `${t.name} is set up`), h('p', null, 'Open points can be finished any time in Tenants.'), h('div', { cls: 'rows' }, check(t.confirmed, 'Customer accepted the invitation', 'Waiting for the customer'), check(!!v, 'Venue created', ''), check(on, 'Subscription runs', 'No subscription, the venue is closed'), check(v.cameras.some((c) => c.online), 'Camera online', v.cameras.length ? 'Camera added, not online yet' : 'No camera yet'), check(false, '', 'AI model: not available yet'), check(v.products > 0, `${v.products} products`, 'No products yet, the owner can add them')),
      !t.confirmed && inviteCard(id, t.email, t.language), action('Finish', async () => { await api.rpc('admin_finish_setup', { p_owner: id }); go('tenant/' + id); }, { cls: 'wide' })]);
  }
  const steps = (i, t, content) => [h('div', { cls: 'between' }, back('tenants', t ? 'Continue later' : 'Cancel'), h('small', null, i === 6 ? 'All steps done' : `Step ${i + 1} of 6 · ${STEPS[i]}`)), h('div', { cls: 'progress' }, STEPS.map((s, k) => t && k !== i ? h('a', { href: `#/setup/${t.id}/${k}`, title: s, 'aria-label': s, cls: k <= i ? 'on' : '' }) : h('i', { cls: k <= i ? 'on' : '' }))), h('div', { cls: 'narrow stack' }, ...content)];

  // ----- announcements -----
  const draft = () => store.get('announcement') ?? { id: crypto.randomUUID(), category: 'news', main: 'en', url: '', image: '', texts: {} };
  const full = (t) => !!t && !!t.title?.trim() && !!t.body?.trim(), blank = (t) => !t || !Object.values(t).some((x) => x?.trim());
  const content = (d) => ({ category: d.category, main: d.main, url: d.url.trim(), image: d.image.trim(), texts: Object.fromEntries(Object.entries(d.texts).filter(([, t]) => full(t))) });
  function problem(d) {
    if (!full(d.texts[d.main])) return `Write a title and a message in ${NAMES[d.main]}.`;
    const half = Object.keys(d.texts).find((l) => !blank(d.texts[l]) && !full(d.texts[l])); if (half) return `${NAMES[half]}: title and message belong together. Complete or empty both.`;
    if ([d.url, d.image].some((u) => u.trim() && !/^https:\/\/[^\s"<>]+$/.test(u.trim()))) return 'Links have to start with https://';
    return !d.url.trim() && Object.values(d.texts).some((t) => t.button?.trim()) ? 'The button needs a link.' : null;
  }
  const deliver = async (id, tell) => { let before = Infinity; for (;;) { const { left } = await fn({ action: 'send_announcement', id }); tell(left); if (left === 0 || left >= before) return left; before = left; } };
  async function write() {
    const audience = await api.rpc('admin_announcement_audience'), total = Object.values(audience).reduce((a, b) => a + b, 0), d = draft(); let language = d.main;
    const box = h('div', { cls: 'narrow stack' }), says = h('p', { cls: 'note' }), buttons = [];
    const check = () => { store.set('announcement', d); const p = problem(d); says.textContent = p ?? ''; buttons.forEach((b) => { b.disabled = !!p || (b.dataset.all && total === 0); }); };
    const draw = () => {
      const t = d.texts[language] ??= {}, put = (k) => (e) => { t[k] = e.target.value; check(); }, line = (l, k, rows) => field(l, h(rows ? 'textarea' : 'input', { rows, value: t[k] ?? '', oninput: put(k), dir: language === 'ar' ? 'rtl' : 'ltr' }));
      const show = [d.main, ...Object.keys(NAMES).filter((l) => l !== d.main && (audience[l] > 0 || !blank(d.texts[l])))];
      const test = (what) => action(what === 'preview_announcement' ? `Preview in ${NAMES[language]}` : 'Send a test to me', async () => { const r = await fn({ action: what, content: content(d), language }); if (r.html) dialog(r.subject, h('iframe', { sandbox: '', srcdoc: r.html, title: 'Preview' })).classList.add('wide'); else toast('Test sent to ' + r.to, { color: 'green' }); }, { cls: 'quiet', fail: (e) => toast(mailText(e)) });
      const send = h('button', { cls: 'button wide', 'data-all': 'yes', onclick: () => confirm(`Send this email to ${total} customer${total === 1 ? '' : 's'}?`, 'It cannot be taken back.', 'Send now', async () => {
        await api.rpc('admin_create_announcement', { p_id: d.id, p_content: content(d) }); says.textContent = 'Sending. Keep this page open.';
        deliver(d.id, (left) => { says.textContent = `Sending, ${left} left. Keep this page open.`; }).then((left) => { toast(left ? `${left} are still waiting. Continue from the list in a few minutes.` : 'Finished.', { color: 'green' }); }, (e) => toast(mailText(e) + ' Continue from the list.')).finally(() => { store.set('announcement', null); go('announcements'); });
      }, false) }, `Send to all tenants (${total})`);
      buttons.splice(0, 9, test('preview_announcement'), test('test_announcement'), send);
      box.replaceChildren(h('div', { cls: 'two' }, field('Type', select([['news', 'News'], ['feature', 'New feature'], ['maintenance', 'Maintenance'], ['important', 'Important'], ['offer', 'Offer']], d.category, (v) => { d.category = v; check(); })), field('Main language', select(LANGS, d.main, (v) => { d.main = language = v; draw(); }))),
        note('Your text is not translated automatically. Customers whose language you leave empty get the main language.'), h('div', { cls: 'chips' }, show.map((l) => h('button', { cls: 'chip blue' + (l === language ? ' on' : ''), onclick: () => { language = l; draw(); } }, (full(d.texts[l]) ? '✓ ' : '') + NAMES[l] + (audience[l] ? ` · ${audience[l]}` : '')))),
        card(line('Title', 'title'), line('Introduction (optional)', 'intro', 2), line('Message', 'body', 7), line('Highlighted box (optional)', 'highlight', 2), line('Button text (optional)', 'button')), card(field('Button link', input({ value: d.url, placeholder: 'https://…', oninput: (e) => { d.url = e.target.value; check(); } })), field('Picture link', input({ value: d.image, placeholder: 'https://…', oninput: (e) => { d.image = e.target.value; check(); } }))),
        says, h('div', { cls: 'buttons' }, buttons[0], buttons[1]), send, note(total ? 'Goes to every customer who accepted the invitation and has announcements switched on.' : 'There is no customer yet who accepted the invitation.'));
      check();
    };
    draw(); return [back('announcements', 'Announcements'), h('h1', null, 'New announcement'), box];
  }

  const pages = {
    async tenants() {
      const list = await api.rpc('admin_tenants'), rows = h('div', { cls: 'rows' }), draw = (q = '') => rows.replaceChildren(...list.filter((t) => (t.name + ' ' + t.email).toLowerCase().includes(q.trim().toLowerCase())).map((t) => row({ to: 'tenant/' + t.id, title: t.name || 'No name', sub: `${t.email} · ${t.venues} venues · ${t.cameras_online}/${t.cameras_total} cameras · ${t.workers} employees`, end: h('span', { cls: 'end' }, pill(t.confirmed === false ? 'Invited' : cap(t.status), t.confirmed === false ? 'orange' : t.status === 'active' ? 'green' : 'red'), t.setup_done === false && pill('Finish setup', 'blue'), t.open_risks > 0 && pill(`${t.open_risks} open`, 'orange')) })));
      draw(); return [head('Tenants', `${list.length} customers`, h('a', { cls: 'button small quiet', href: '#/announcements' }, icon('megaphone'), 'Announcements'), h('a', { cls: 'button small', href: '#/setup/new' }, icon('plus'), 'New')), list.length > 5 && h('div', { cls: 'search' }, icon('search'), input({ type: 'search', placeholder: 'Search name or email', oninput: (e) => draw(e.target.value) })), list.length ? rows : empty('venue', 'No customers yet', 'Add the first one. You set up everything step by step while the customer accepts the invitation.')];
    },
    async tenant(id) {
      const t = await tenant(id), again = () => go('tenant/' + id), save = async (x) => { try { await api.rpc('admin_set_tenant', { p_owner: id, p_status: t.status, p_services: t.services, p_max_venues: t.max_venues, p_note: t.note, ...x }); } catch (e) { toast(message(e)); } again(); }, mail = async (l, a) => { try { await api.rpc('admin_set_mail_options', { p_owner: id, p_language: l, p_announcements: a }); } catch (e) { toast(message(e)); } again(); };
      const memo = h('textarea', { rows: 3, value: t.note, placeholder: 'For example the contract' }), max = input({ type: 'number', min: 1, max: 100, value: t.max_venues });
      return [back('tenants', 'Tenants'), head(t.name || 'No name', t.email, pill(cap(t.status), t.status === 'active' ? 'green' : 'red', true), t.status === 'active' ? h('button', { cls: 'button small quiet red', onclick: () => confirm('Suspend this tenant?', 'The owner, all employees and all cameras stop working at once. No data is deleted.', 'Suspend', () => save({ p_status: 'suspended' })) }, 'Suspend') : action('Activate', () => save({ p_status: 'active' }), { cls: 'small' })),
        t.confirmed === false && inviteCard(id, t.email, t.language), (t.setup_done === false || !t.venues.length) && h('a', { cls: 'button wide', href: '#/setup/' + id }, 'Continue the setup'),
        h('div', { cls: 'columns' }, h('div', { cls: 'stack' },
          group('Venues, cameras and PIN', null, t.venues.length ? t.venues.map((v) => row({ ic: 'venue', color: v.is_active ? 'green' : 'gray', title: v.name, value: v.cameras.length ? `${v.cameras.filter((c) => c.online).length}/${v.cameras.length} online` : 'No cameras', to: `location/${id}/${v.id}` })) : note('No venue yet.')),
          group('Services', 'Changes work at once. The server refuses a service that is off, whatever version of the app is used.', SERVICES.map(([s, n, sub]) => toggle(n, t.services.includes(s), (on) => save({ p_services: on ? [...t.services, s] : t.services.filter((x) => x !== s) }), sub)))),
        h('div', { cls: 'stack' }, group('Emails', 'Invitation, password emails and announcements use this language.', h('div', { cls: 'row' }, h('span', { cls: 'grow' }, 'Language'), select(LANGS, t.language, (l) => mail(l, t.announcements))), toggle('Gets announcements', t.announcements, (on) => mail(t.language, on))),
          group('Account', null, row({ ic: 'brain', color: 'purple', title: 'AI rules', value: t.ai_custom ? 'Own rules' : 'Platform default', to: 'rules/' + id }), t.confirmed && row({ ic: 'mail', title: 'Email a password link', run: () => fn({ action: 'email_password_link', ownerId: id }).then(() => toast('Sent. The link works for 60 minutes.', { color: 'green' }), (e) => toast(mailText(e))) }),
            row({ ic: 'key', color: 'orange', title: 'Reset password', run: () => confirm('Reset the password?', 'The owner is signed out and needs the new temporary password. They choose their own at the next sign-in.', 'Reset password', async () => { const r = await fn({ action: 'reset_password', ownerId: id }); setTimeout(() => secret('New temporary password', 'Give it to the owner, in person or by phone.', [['Temporary password', r.password]]), 50); }) })),
          group(`Employees (${t.workers.length})`, null, t.workers.length ? t.workers.map((w) => row({ title: w.name, sub: w.venue, end: pill(w.active ? 'Active' : 'Removed', w.active ? 'green' : '') })) : note('None')),
          card(h('h2', null, 'Internal'), field('Venue limit', max), field('Note, only visible here', memo), action('Save', () => save({ p_max_venues: Math.min(100, Math.max(1, Math.trunc(Number(max.value)) || 1)), p_note: memo.value })))))];
    },
    setup,
    async location(tid, vid) {
      const t = await tenant(tid), v = t.venues.find((x) => x.id === vid), again = () => go(`location/${tid}/${vid}`); if (!v) return [back('tenant/' + tid, t.name), errorBar('This venue no longer exists.')];
      return [back('tenant/' + tid, t.name), head(v.name, v.address), group('Venue', null, row({ ic: 'cash', color: 'green', title: 'Subscription and cameras paid for', to: 'subscription/' + vid }), row({ ic: 'cup', color: 'orange', title: 'Products', value: v.products, to: `products/${tid}/${vid}` })), ...cameras(v, again),
        group('Venue PIN', null, v.has_pin ? row({ ic: 'lock', color: 'purple', title: 'Remove the PIN', run: () => confirm('Remove the PIN?', 'The owner chooses a new one the next time the venue is opened.', 'Remove PIN', async () => { await api.rpc('admin_reset_venue_pin', { p_location: vid }); again(); }) }) : note('No PIN set. The owner chooses one when opening the venue.'))];
    },
    async products(tid, vid) { return products(vid, back(`location/${tid}/${vid}`, 'Venue'), () => go(`products/${tid}/${vid}`)); },
    async rules(id) { const t = await tenant(id); return [back('tenant/' + id, t.name), h('h1', null, 'AI rules'), h('div', { cls: 'narrow' }, rules(id, t.ai, t.ai_custom, () => go('rules/' + id)))]; },
    async billing() {
      const d = await api.rpc('admin_billing'), c = d.settings.currency, open = d.venues.reduce((n, s) => n + s.open_amount, 0), rank = (s) => s.open_amount > 0 ? (s.state === 'unpaid' ? 0 : 1) : s.state === 'none' ? 2 : s.state === 'active' ? 3 : 4, stat = (t, v, k = '') => h('div', { cls: 'stat' }, h('span', null, t), h('b', { cls: k }, fmt.money(v, c)));
      return [head('Billing', 'Cash, one subscription per venue'), h('div', { cls: 'stats three' }, stat('Every month', d.monthly_total), stat('Received this month', d.received_this_month, 'green'), stat('To collect', open, open > 0 ? 'orange' : '')),
        group('Venues', null, d.venues.length ? [...d.venues].sort((a, b) => rank(a) - rank(b)).map((s) => row({ dot: color(s) || 'gray', title: s.venue, sub: [s.tenant, s.until && (s.auto_renew ? 'renews ' : 'ends ') + fmt.day(s.until)].filter(Boolean).join(' · '), to: 'subscription/' + s.location_id, end: h('span', { cls: 'end' }, h('b', null, fmt.money(s.open_amount > 0 ? s.open_amount : s.monthly, s.currency)), h('small', { cls: color(s) }, state(s))) })) : note('No venues yet')),
        group('Prices', 'New prices count from the next month of each venue.', row({ ic: 'cash', color: 'green', title: 'Prices and rules', value: `${fmt.money(d.settings.base, c)} + ${fmt.money(d.settings.camera, c)}`, to: 'prices' }))];
    },
    async subscription(vid) {
      const d = await api.rpc('admin_billing'), s = d.venues.find((x) => x.location_id === vid), p = d.settings; if (!s) return [back('billing', 'Billing'), errorBar('This venue no longer exists.')];
      const again = () => go('subscription/' + vid), act = async (a, v = null) => { try { await api.rpc('admin_subscription', { p_location: vid, p_action: a, p_value: v }); } catch (e) { toast(message(e)); } again(); }, pay = async (x, st) => { await api.rpc('admin_payment', { p_id: x.id, p_status: st }); again(); };
      const kind = (x) => x.kind === 'gift' ? 'Free time' : x.kind === 'cameras' ? 'More cameras, rest of the month' : 'Month from ' + fmt.day(x.from), open = s.payments.filter((x) => x.status === 'open'), closed = s.payments.filter((x) => x.status !== 'open');
      const cams = (n) => { const m = p.base + Math.max(0, n - p.included) * p.camera; confirm(`Change to ${n} cameras?`, `${fmt.money(m, p.currency)} a month from the next month. ` + (m > s.monthly && s.state === 'active' ? 'The rest of this month is added to what the owner pays now.' : 'Nothing changes this month.'), `${n} cameras`, () => act('cameras', n), false); };
      return [back('billing', 'Billing'), head(s.venue, s.tenant, pill(state(s), color(s), true)), card(h('div', null, h('span', { cls: 'big' }, fmt.money(s.monthly, s.currency)), ` a month · ${s.cameras} camera${s.cameras === 1 ? '' : 's'}`), s.until && note((new Date(s.until) < new Date() ? 'Ended ' : s.auto_renew ? 'Next month starts ' : 'Ends ') + fmt.day(s.until)), ['none', 'ended'].includes(s.state) && action('Start', () => act('start'), { cls: 'wide' })),
        open.length > 0 && group('To collect in cash', null, open.map((x) => h('div', { cls: 'row' }, h('span', { cls: 'grow' }, h('span', null, kind(x)), h('small', { cls: new Date(x.due_at) < new Date() ? 'red' : '' }, `No. ${x.id} · due ${fmt.day(x.due_at)}`)), h('span', { cls: 'end' }, h('b', null, fmt.money(x.amount, x.currency)), h('span', { cls: 'buttons' }, action('Cash received', () => pay(x, 'paid'), { cls: 'small' }), action('Waive', () => pay(x, 'waived'), { cls: 'small quiet' })))))),
        group('Subscription', 'Off closes the venue for the owner, employees and cameras.', s.state !== 'none' && [toggle('On', s.state !== 'disabled', (on, i) => { if (on) act('enable'); else { i.checked = true; confirm('Switch this venue off?', 'Owner, employees and cameras of this venue stop working at once. No data is deleted.', 'Switch off', () => act('disable')); } }), toggle('Renews automatically', s.auto_renew, (on) => act('auto_renew', on ? 1 : 0)),
          h('div', { cls: 'row' }, h('span', { cls: 'grow' }, 'Cameras'), h('button', { cls: 'round', disabled: s.cameras <= 1, 'aria-label': 'One camera less', onclick: () => cams(s.cameras - 1) }, '−'), h('b', null, s.cameras), h('button', { cls: 'round', disabled: s.cameras >= 50, 'aria-label': 'One camera more', onclick: () => cams(s.cameras + 1) }, '+'))],
          row({ ic: 'gift', color: 'purple', title: 'Give free months', run: () => { const x = dialog('How many free months?', h('p', null, 'Added at the end of the current time. A closed venue opens now. Money that is still owed stays owed.'), h('div', { cls: 'buttons' }, [1, 2, 3, 6, 12].map((n) => action(String(n), async () => { x.close(); await act('gift', n); }, { cls: 'quiet' })))); } })),
        closed.length > 0 && group('History', null, closed.map((x) => row({ title: kind(x), sub: `${fmt.day(x.from)} – ${fmt.day(x.to)}`, end: h('span', { cls: 'end' }, fmt.money(x.amount, x.currency), h('small', { cls: 'green' }, x.status === 'paid' ? 'Paid' : 'Free'), x.kind !== 'gift' && h('button', { cls: 'link', onclick: () => confirm('Not received?', 'The payment is open again.', 'Reopen', () => pay(x, 'open')) }, 'Undo')) })))];
    },
    async prices() {
      const { settings: s } = await api.rpc('admin_billing'), num = (v, step = 1) => input({ type: 'number', min: 0, step, value: v }), a = num(s.base, 0.01), b = num(s.camera, 0.01), g = num(s.grace_days), t = num(s.trial_days), c = input({ value: s.contact, maxlength: 200 });
      return [back('billing', 'Billing'), h('h1', null, 'Prices and rules'), h('div', { cls: 'narrow' }, card(field(`Per venue and month (${s.currency})`, a, `${s.included} camera and all services are included.`), field(`Each further camera (${s.currency})`, b), field('Days to pay', g, 'After that the venue closes by itself. It opens the moment you confirm the cash.'), field('Free trial days for new venues', t, 'Without a trial a new venue stays closed until you start its subscription.'), field('Contact shown to owners', c),
        action('Save', async () => { await api.rpc('admin_set_billing', { p: { base: Number(a.value), camera: Number(b.value), grace_days: Math.trunc(Number(g.value)), trial_days: Math.trunc(Number(t.value)), contact: c.value.trim() } }); toast('Saved.', { color: 'green' }); }, { cls: 'wide' })))];
    },
    async system() {
      const s = await api.rpc('admin_system'), bad = s.recordings_overdue + s.deletions_failed, stat = (t, v, n, ok) => h('div', { cls: 'stat' }, h('span', null, t), h('b', null, v), pill(n, ok ? 'green' : 'orange'));
      return [head('System', 'Health of the whole platform'), h('div', { cls: 'stats' }, stat('Active tenants', s.tenants_active, s.tenants_pending ? `${s.tenants_pending} waiting` : 'None waiting', !s.tenants_pending), stat('Cameras online', `${s.cameras_online} / ${s.cameras_total}`, s.cameras_online === s.cameras_total ? 'OK' : `${s.cameras_total - s.cameras_online} offline`, s.cameras_online === s.cameras_total), stat('Boxes online', `${s.gateways_online} / ${s.gateways_total}`, s.gateways_online === s.gateways_total ? 'OK' : 'Check', s.gateways_online === s.gateways_total), stat('48 h deletion', bad ? bad : 'OK', bad ? 'Overdue videos' : 'Nothing overdue', !bad)),
        group('Camera problems', null, s.camera_problems.length ? s.camera_problems.map((p) => row({ dot: 'red', title: `${p.camera} · ${p.venue}`, sub: [p.tenant, p.error ?? p.state, p.last_seen_at && 'last picture ' + fmt.ago(p.last_seen_at)].filter(Boolean).join(' · '), to: 'tenant/' + p.tenant_id })) : note('No problems')),
        group('What the team changed', null, s.log.length ? s.log.map((e) => row({ title: e.action.replaceAll('_', ' ').replaceAll('.', ': '), sub: e.tenant, value: fmt.ago(e.at) })) : note('Nothing yet'))];
    },
    async ai() { const s = await api.rpc('admin_system'); return [head('AI', 'Rules for every tenant without its own'), h('div', { cls: 'narrow stack' }, noModel(), rules(null, s.ai, false))]; },
    async account() {
      return [head('Account', 'STOCKVISION GO team', pill('Super Admin', 'purple')), card(h('b', null, auth.session?.email)), group('Emails to customers', null, row({ ic: 'megaphone', color: 'purple', title: 'Announcements', to: 'announcements' }), row({ ic: 'mail', title: 'Email sender (SMTP)', to: 'mail' }), row({ ic: 'globe', color: 'green', title: 'Web address', to: 'web' })),
        group('Security', "You see tenants, cameras and system health. Customers' sales are blocked for this role on the server.", row({ ic: 'key', color: 'gray', title: 'Change password', to: 'password' }), row({ ic: 'out', color: 'red', title: 'Sign out', danger: true, run: signOut }))];
    },
    async password() { return [back('account', 'Account'), h('h1', null, 'Change password'), h('div', { cls: 'narrow' }, card(passwordForm(async () => toast('Password changed.', { color: 'green' }))))]; },
    async web() {
      const now = await api.rpc('admin_web_url'), save = (u) => async () => { await api.rpc('admin_set_web_url', { p_url: u }); go('web'); };
      return [back('account', 'Account'), h('h1', null, 'Web address'), h('div', { cls: 'narrow stack' }, h('p', null, 'Links in invitations and password emails open this address. Customers can then create their password in any browser, also without the app.'), card(h('b', null, now ?? 'Not set: the links only work on an iPhone with the app.')),
        now !== location.origin && action(`Use ${location.origin}`, save(location.origin), { cls: 'wide', fail: () => toast('This address cannot be used. It has to be a public https:// address.') }), now && action('Remove', save(''), { cls: 'quiet' }))];
    },
    async mail() {
      const m = await api.rpc('admin_mail'), host = input({ value: m.host, placeholder: 'smtp.example.com', autocapitalize: 'off' }), port = input({ type: 'number', min: 1, max: 65535, value: m.port }), safe = select([['tls', 'SSL/TLS'], ['starttls', 'STARTTLS']], m.security), user = input({ value: m.username, placeholder: 'name@example.com', autocapitalize: 'off', autocomplete: 'off' }), pass = input({ type: 'password', autocomplete: 'new-password', placeholder: m.has_password ? 'Unchanged' : '' }), name = input({ value: m.from_name, maxlength: 80 }), from = input({ type: 'email', value: m.from_email }), hint = h('p', { cls: 'note' });
      const tell = () => { const b = ['25', '587'].includes(port.value); hint.className = 'note' + (b ? ' orange' : ''); hint.textContent = b ? 'Supabase, where our server runs, blocks ports 25 and 587. Ask your provider for another one, usually 465 or 2525.' : 'Usually 465 with SSL/TLS, or 2525 with STARTTLS. Your email provider lists it under SMTP.'; };
      port.oninput = () => { safe.value = ['465', '2465'].includes(port.value) ? 'tls' : 'starttls'; tell(); }; tell();
      return [back('account', 'Account'), h('h1', null, 'Email sender'), h('div', { cls: 'narrow stack' }, card(field('Server', host), h('div', { cls: 'two' }, field('Port', port), field('Encryption', safe)), hint), card(field('User name', user), field('Password', pass, 'Some providers need an app password instead of the normal one. It is stored encrypted and never shown again.')), card(h('h2', null, 'Sender the customer sees'), field('Name', name), field('Address', from)),
        action('Save and send me a test', async () => {
          try { await api.rpc('admin_save_mail', { p: { host: host.value.trim(), port: Number(port.value), security: safe.value, username: user.value.trim(), password: pass.value, from_name: name.value.trim(), from_email: from.value.trim() } }); } catch (e) { toast(e.status === 400 ? `Not saved: ${e.message}.` : message(e)); return; }
          pass.value = ''; pass.placeholder = 'Unchanged';
          try { const r = await fn({ action: 'test_email' }); toast(`Saved. A test is on its way to ${r.to}. Look in the spam folder too.`, { color: 'green' }); } catch (e) { toast('Saved, but the test failed. ' + mailText(e)); }
        }, { cls: 'wide' }))];
    },
    async announcements() {
      const list = await api.rpc('admin_announcements'), send = (a, retry) => action(retry ? 'Try the failed ones again' : 'Continue sending', async () => { if (retry) await api.rpc('admin_retry_announcement', { p_id: a.id }); await deliver(a.id, () => {}); go('announcements'); }, { cls: 'quiet', fail: (e) => { toast(mailText(e)); go('announcements'); } });
      return [back('account', 'Account'), head('Announcements', null, h('a', { cls: 'button small', href: '#/write' }, icon('edit'), 'Write')), list.length ? list.map((a) => card(h('div', { cls: 'between' }, h('h2', null, a.title), h('small', null, fmt.ago(a.created_at))), h('div', { cls: 'pills' }, pill(`${a.sent} sent`, 'green'), a.waiting > 0 && pill(`${a.waiting} waiting`, 'orange'), a.failed.length > 0 && pill(`${a.failed.length} failed`, 'red')), a.failed.map((f) => note(`${f.name}: ${mailProblem(f.error)}`)), a.waiting > 0 ? send(a, false) : a.failed.length > 0 && send(a, true))) : empty('megaphone', 'Nothing sent yet', 'An announcement goes by email to every customer, in their language.')];
    },
    write,
  };
  for (const [p, t] of Object.entries({ tenant: 'tenants', setup: 'tenants', location: 'tenants', products: 'tenants', rules: 'tenants', subscription: 'billing', prices: 'billing', password: 'account', web: 'account', mail: 'account', announcements: 'account', write: 'account' })) pages[p].tab = t;
  return shell(root, { title: 'Super Admin', accent: 'admin', start: 'tenants', live: ['tenants', 'system', 'location'], pages, tabs: [['tenants', 'Tenants', 'venue'], ['billing', 'Billing', 'cash'], ['system', 'System', 'pulse'], ['ai', 'AI', 'brain'], ['account', 'Account', 'person']] });
}
