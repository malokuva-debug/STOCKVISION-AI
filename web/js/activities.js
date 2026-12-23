// Activities: list, filters, details with recording and review. Used by owners and employees.
import { isSealed, vault } from './vault.js';
import { action, back, card, empty, errorBar, fmt, go, h, head, icon, message, note, pill, productArt, row, select, spinner, toast, tr } from './core.js';

export const CLASSES = { confirmed_sale: ['green', 'check'], suspicious: ['orange', 'warn'], action_required: ['red', 'stop'] };
export const className = (c) => c === 'confirmed_sale' ? tr('Confirmed Sale') : c === 'suspicious' ? tr('Suspicious') : tr('Action Required');
const statusName = (s) => s === 'open' ? tr('Open') : s === 'acknowledged' ? tr('Acknowledged') : tr('Resolved');
export function title(a) {
  if (a.classification === 'confirmed_sale') return tr('Confirmed Sale');
  if (a.classification === 'action_required') return tr('Action Required');
  if (a.kind === 'needs_review') return tr('Detection needs review');
  return a.kind === 'disappeared' || a.kind === 'left_without_sale' ? tr('Suspicious activity — requires review') : a.title;
}
const detail = (a) => a.kind === 'confirmed_sale' ? tr('The order was on the counter, complete, identified and stable.') : a.kind === 'needs_review' ? tr('The system could not identify this item with enough confidence.')
  : a.kind === 'disappeared' ? tr('An item disappeared from view in a way normal movement does not explain.') : a.kind === 'left_without_sale' ? tr('A complete order left the counter and no matching sale was recorded.') : a.description;

export function activityRow(a, api) {
  const [color, ic] = CLASSES[a.classification] ?? CLASSES.suspicious;
  return h('a', { cls: 'row activity', href: '#/activity/' + a.id }, a.product_name ? h('span', { cls: 'sold' }, productArt(api, a.product_id, a.product_name), h('i', { cls: color }, icon(ic))) : h('span', { cls: 'tile soft ' + color }, icon(ic)),
    h('span', { cls: 'grow' }, h('span', null, a.product_name ?? title(a)), h('small', null, [a.product_name ? title(a) : null, a.venue_name, a.camera_name].filter(Boolean).join(' · '))),
    h('span', { cls: 'end' }, h('small', null, fmt.ago(a.occurred_at)), a.classification !== 'confirmed_sale' && pill(statusName(a.status), a.status === 'resolved' ? 'green' : color)));
}
/** Every row shows what it is about: the photo of the product, with a small sign for sale or problem. */
export const activityList = (list, api) => h('div', { cls: 'rows' }, list.map((a) => activityRow(a, api)));
export const noActivities = () => empty('pulse', tr('No activities in the last 48 hours'), tr('Sales and events your cameras detect will appear here.'));

/** The filters live as long as the page is open. `venues` is null for an employee, who has only one. */
export function activitiesPage(api, filter, venues, top = null) {
  return async () => {
    const list = h('div', { cls: 'stack' }), chips = h('div', { cls: 'chips three' }), extra = h('div', { cls: 'filters' });
    let shown = [], timer, asked = 0;
    const load = async () => {
      const mine = ++asked;
      try {
        const [page, counts] = await Promise.all([api.activities(filter), api.rpc('activity_counts', { p_location: filter.venue || null })]);
        if (mine !== asked) return;
        shown = page; draw(counts, page.length === 30);
      } catch (e) { if (mine === asked) list.replaceChildren(errorBar(e, load)); }
    };
    const filtered = () => filter.cls || filter.status || filter.camera || filter.query || filter.venue || filter.period;
    const draw = (counts, more) => {
      chips.replaceChildren(...Object.entries(CLASSES).map(([c, [color]]) => h('button', { cls: `chip ${color}${filter.cls === c ? ' on' : ''}`, 'aria-pressed': String(filter.cls === c), onclick: () => { filter.cls = filter.cls === c ? '' : c; load(); } }, `${c === 'confirmed_sale' ? tr('Sales') : className(c)} ${counts[c] ?? 0}`)));
      list.replaceChildren(shown.length ? activityList(shown, api) : filtered() ? empty('search', tr('Nothing matches these filters'), tr('Try fewer filters.'), action(tr('Reset filters'), () => { for (const k of Object.keys(filter)) filter[k] = ''; go('activities'); }, { cls: 'quiet' })) : noActivities());
      if (more) list.append(action('↓', async () => {
        const last = shown.at(-1), next = await api.activities(filter, 30, new Date(new Date(last.occurred_at).getTime() + 1000).toISOString()), have = new Set(shown.map((x) => x.id)), fresh = next.filter((x) => !have.has(x.id));
        shown = shown.concat(fresh); draw(counts, fresh.length > 0 && next.length === 30);
      }, { cls: 'quiet' }));
    };
    const cameras = async () => {
      const own = filter.venue ? await api.cameras(filter.venue).catch(() => []) : [];
      extra.replaceChildren(...[venues && select([['', tr('All venues')], ...venues().map((v) => [v.id, v.name])], filter.venue ?? '', (v) => { filter.venue = v; filter.camera = ''; cameras(); load(); }),
        select([['', tr('Last 48 hours')], ['today', tr('Today')], ['hour', tr('Last hour')]], filter.period ?? '', (v) => { filter.period = v; load(); }),
        select([['', tr('Any status')], ['unresolved', tr('Unresolved')], ['open', tr('Open')], ['acknowledged', tr('Acknowledged')], ['resolved', tr('Resolved')]], filter.status ?? '', (v) => { filter.status = v; load(); }),
        own.length > 0 && select([['', tr('All cameras')], ...own.map((c) => [c.id, c.name])], filter.camera ?? '', (v) => { filter.camera = v; load(); })].filter(Boolean));
    };
    const search = h('input', { type: 'search', placeholder: tr('Search activities, products, cameras…'), 'aria-label': tr('Search activities, products, cameras…'), value: filter.query ?? '', oninput: () => { filter.query = search.value; clearTimeout(timer); timer = setTimeout(load, 350); } });
    await Promise.all([cameras(), load()]);
    return [top, head(tr('Activities'), tr('Everything your cameras reported in the last 48 hours')), h('div', { cls: 'search' }, icon('search'), search), extra, chips, list];
  };
}

/** `can` is what this person may do here. The server checks it again. */
export function activityPage(api, can = () => true) {
  return async function page(id) {
    let d;
    try { d = await api.rpc('activity_detail', { p_id: id }); }
    catch (e) { return [back('activities', tr('Activities')), errorBar(e.message?.includes('unavailable') ? tr('This activity is no longer available. Activities are kept for 48 hours.') : e)]; }
    const again = () => go('activity/' + id), [color] = CLASSES[d.classification] ?? CLASSES.suspicious, sale = d.classification === 'confirmed_sale';
    const fact = (t, v) => h('div', { cls: 'fact' }, h('span', null, t), h('b', null, v));
    const evidence = h('div');
    if (d.recording === 'available') {
      const problem = h('div');
      evidence.append(action(tr('Play recording'), async () => {
        const r = await api.fn('recording-url', { activityId: id }); if (!/^https:\/\//.test(r.url)) throw new Error('bad link');
        const v = h('video', { src: r.url, controls: true, autoplay: true, playsinline: true, controlslist: 'nodownload' });
        evidence.replaceChildren(v, note([d.camera_name, d.venue_name, d.recording_started_at && fmt.dateTime(d.recording_started_at)].filter(Boolean).join(' · ')));
      }, { ic: 'play', cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e)) }), problem);
    } else evidence.append(note(d.recording === 'expired' ? tr('This recording has expired. Recordings are deleted after 48 hours.') : tr('No recording was captured for this activity.')));

    const review = [], open = !sale && d.status !== 'resolved', resolve = can('activities.resolve'), write = can('activities.note');
    const act = (what) => async () => { await api.rpc('review_activity', { p_activity_id: id, p_action: what, p_note: text.value.trim() ? await vault.write(api, text.value.trim()) : null }); again(); };
    const text = h('textarea', { rows: 3, placeholder: tr('Add a note'), 'aria-label': tr('Add a note'), maxlength: 2000 }), needsText = (b) => { const f = () => { b.disabled = !text.value.trim(); }; text.addEventListener('input', f); f(); return b; };
    if (write || (open && resolve)) review.push(text);
    if (open && resolve) review.push(needsText(action(tr('Mark as resolved'), act('resolved'))), note(tr('Write a short note to resolve this activity.')));
    if (open && d.status === 'open' && can('activities.acknowledge')) review.push(action(tr('Acknowledge'), act('acknowledged'), { cls: 'quiet' }));
    if (write) review.push(needsText(action(tr('Save note'), act('note_added'), { cls: 'quiet' })));
    const notes = await Promise.all((d.notes ?? []).map(async (n) => ({ at: n.at, sealed: isSealed(n.text), text: await vault.read(n.text) })));
    const step = { created: tr('Detected'), acknowledged: tr('Acknowledged'), resolved: tr('Resolved') };
    return [back('activities', tr('Activities')), h('div', { cls: 'columns' }, h('div', { cls: 'stack' },
      d.product_name && h('div', { cls: 'soldbig' }, productArt(api, d.product_id, d.product_name), h('b', null, d.product_name)),
      card(h('div', { cls: 'pills' }, pill(className(d.classification), color, true), !sale && pill(statusName(d.status))), h('h1', null, title(d)), h('p', null, detail(d)), d.classification === 'action_required' && h('p', { cls: 'red' }, tr('The same behaviour was detected more than three times on this camera within 24 hours.'))),
      evidence,
      review.length > 0 && card(h('h2', null, tr('Review')), ...review)), h('div', { cls: 'stack' },
      card(fact(tr('Venue'), d.venue_name), fact(tr('Camera'), d.camera_name ?? '—'), fact(tr('Product'), d.product_name ?? tr('Not recognised')), fact(tr('Time'), fmt.dateTime(d.occurred_at)), fact(tr('AI confidence'), d.confidence === null ? '—' : Math.round(d.confidence * 100) + '%'), fact(tr('Order state'), d.fill_state === 'full' ? tr('Complete') : d.fill_state === 'unknown' ? tr('Not determined') : tr('Not complete'))),
      !sale && note(tr('This is an automatic observation, not proof of wrongdoing. A person needs to review it.')),
      d.related?.length > 0 && card(h('h2', null, tr('Previous occurrences')), d.related.map((r) => row({ title: fmt.dateTime(r.occurred_at), value: statusName(r.status), to: 'activity/' + r.id, dot: CLASSES[r.classification]?.[0] }))),
      card(h('h2', null, tr('Timeline')), d.timeline.map((s) => fact(step[s.action] ?? tr('Note added'), fmt.dateTime(s.at)))),
      notes.length > 0 && card(h('h2', null, tr('Internal notes')), notes.map((n) => h('div', { cls: 'quote' }, n.text ?? h('span', { cls: 'sealed' }, icon('lock'), tr('Encrypted. Only the owner can read it.')), h('small', null, fmt.dateTime(n.at)))))))];
  };
}

export const isOnline = (c) => c.is_active && c.connection_state === 'online' && c.last_health_check_at && Date.now() - new Date(c.last_health_check_at) < 180000;
export function cameraState(c) {
  if (isOnline(c)) return [tr('Online'), 'green'];
  if (c.connection_state === 'unconfigured') return [c.kind === 'phone' ? tr('Used from the phone') : tr('Not connected yet'), ''];
  return c.connection_state === 'connecting' ? [tr('Connecting…'), ''] : [tr('Offline'), 'red'];
}
