// Revenue on the screen and as PDF: an owner's sales, or what Gastro Smart received. Same page, different numbers.
import { svg } from './glass.js';
import { action, card, empty, errorBar, field, fmt, group, h, head, icon, lang, myZone, note, pill, productArt, row, select, spinner, tr } from './core.js';

const day = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const span = (id) => { const n = new Date(), y = n.getFullYear(), m = n.getMonth(), to = day(n); return { today: [to, to], week: [day(new Date(y, m, n.getDate() - 6)), to], month: [day(new Date(y, m, 1)), to], last: [day(new Date(y, m - 1, 1)), day(new Date(y, m, 0))], year: [day(new Date(y, 0, 1)), to], before: [day(new Date(y - 1, 0, 1)), day(new Date(y - 1, 11, 31))] }[id]; };
const chosen = { owner: { id: 'month' }, admin: { id: 'month' } };
const noon = (d) => new Date(d + 'T12:00:00'), monthOf = (m) => new Intl.DateTimeFormat(lang() === 'sq' && !Intl.DateTimeFormat.supportedLocalesOf('sq').length ? 'en-GB' : lang(), { month: 'short' }).format(noon(m + '-01'));

function chart(list, show) {
  const top = Math.max(...list.map((x) => x.value), 0); if (!top || list.length < 2) return null;
  const every = Math.ceil(list.length / 8);
  return h('div', { cls: 'bars', role: 'img', 'aria-label': list.filter((x) => x.value === top).map((x) => `${x.name}: ${show(x.value)}`)[0] }, h('small', { cls: 'top' }, show(top)), h('div', null, list.map((x, i) => h('div', { title: `${x.name}: ${show(x.value)}` }, h('i', { cls: x.value === top ? 'max' : '', style: `height:${(x.value / top * 100).toFixed(1)}%` }), h('small', null, i % every === 0 ? x.name : '')))));
}
/** The last 7 days as a golden line. */
export function trendCard(days, currency) {
  const top = Math.max(...days.map((d) => d.total), 0), unit = 10 ** Math.floor(Math.log10(top || 1)), max = top ? [1, 1.5, 2, 3, 4, 6, 8, 10].map((k) => k * unit).find((x) => x >= top) : 1, W = 340, H = 150, left = 46, x = (i) => left + 10 + i * (W - left - 24) / Math.max(1, days.length - 1), y = (v) => 12 + (H - 40) * (1 - v / max);
  const short = (v) => new Intl.NumberFormat(lang() === 'en' ? 'en' : 'de', { maximumFractionDigits: 1, notation: v >= 10000 ? 'compact' : 'standard' }).format(v) + (currency === 'EUR' ? ' €' : ''), points = days.map((d, i) => `${x(i)} ${y(d.total)}`), name = (d) => new Intl.DateTimeFormat(lang() === 'sq' ? 'sq' : 'en-GB', { weekday: 'short' }).format(noon(d)).replace('.', '');
  const text = (s, o) => { const t = svg('text', o); t.textContent = s; return t; };
  return card(h('h2', null, tr('Last 7 days')), top ? svg('svg', { class: 'trend', viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': days.map((d) => `${name(d.day)} ${short(d.total)}`).join(', ') },
    svg('defs', {}, svg('linearGradient', { id: 'gold', x1: 0, y1: 0, x2: 0, y2: 1 }, svg('stop', { offset: 0, 'stop-color': '#f5b82e', 'stop-opacity': 0.32 }), svg('stop', { offset: 1, 'stop-color': '#f5b82e', 'stop-opacity': 0 }))),
    ...[0, 0.5, 1].flatMap((k) => [svg('line', { class: 'grid', x1: left, x2: W - 4, y1: y(max * k), y2: y(max * k) }), text(short(max * k), { x: left - 6, y: y(max * k) + 4, 'text-anchor': 'end' })]),
    svg('path', { d: `M${points.join('L')}L${x(days.length - 1)} ${y(0)}L${x(0)} ${y(0)}Z`, fill: 'url(#gold)' }), svg('path', { d: `M${points.join('L')}`, fill: 'none', stroke: '#f5b82e', 'stroke-width': 2.4, 'stroke-linejoin': 'round', 'stroke-linecap': 'round' }),
    ...days.flatMap((d, i) => [svg('circle', { cx: x(i), cy: y(d.total), r: 3.6, fill: '#f5b82e' }), text(name(d.day), { x: x(i), y: H - 6, 'text-anchor': 'middle' })])) : note(tr('No sales in this period')));
}
const share = (name, value, all, text, sub, art) => h('div', { cls: 'share' }, h('div', { cls: 'between' }, art, h('span', { cls: 'grow' }, name, sub && h('small', null, sub)), h('b', null, text)), h('i', null, h('i', { style: `width:${all > 0 ? Math.max(1, value / all * 100).toFixed(1) : 0}%` })));

export function reportPage(api, kind, top, venues = [], venue) {
  const c = chosen[kind], admin = kind === 'admin', presets = admin ? [['month', tr('This month')], ['last', tr('Last month')], ['year', tr('This year')], ['before', tr('Last year')]] : [['today', tr('Today')], ['week', tr('7 days')], ['month', tr('This month')], ['last', tr('Last month')], ['year', tr('This year')]];
  const box = h('div', { cls: 'stack' }), chips = h('div', { cls: 'chips' }), own = h('div', { cls: 'two' }); let run = 0;
  const range = () => c.id === 'own' ? [c.from, c.to] : span(c.id);
  const load = async () => {
    const mine = ++run, [from, to] = range(); chips.replaceChildren(...presets.map(([id, t]) => h('button', { cls: 'chip blue' + (c.id === id ? ' on' : ''), onclick: () => { c.id = id; load(); } }, t)), h('button', { cls: 'chip blue' + (c.id === 'own' ? ' on' : ''), onclick: () => { if (c.id !== 'own') [c.from, c.to] = range(); c.id = 'own'; load(); } }, tr('Choose dates')));
    const date = (k) => h('input', { type: 'date', value: c[k], max: day(new Date()), onchange: (e) => { if (e.target.value) { c[k] = e.target.value; load(); } } });
    own.hidden = c.id !== 'own'; if (c.id === 'own') own.replaceChildren(field(tr('From'), date('from')), field(tr('To'), date('to')));
    if (from > to || noon(to) - noon(from) > 366 * 864e5) { box.replaceChildren(errorBar(tr('Choose up to one year, from an earlier to a later day.'))); pdf.disabled = true; return; }
    box.replaceChildren(spinner());
    try { const r = await api.rpc(admin ? 'admin_report' : 'owner_report', { p_from: from, p_to: to, ...(admin ? { p_timezone: myZone() } : { p_location: c.venue || null }) }); if (mine === run) { box.replaceChildren(...(admin ? income(r) : sales(r, api)).flat().filter(Boolean)); pdf.disabled = false; } }
    catch (e) { if (mine === run) box.replaceChildren(errorBar(e, load)); }
  };
  const pdf = action(tr('Export PDF'), async () => {
    const [from, to] = range(), blob = await api.send('POST', '/functions/v1/report', { body: { kind, from, to, language: lang(), timezone: myZone(), ...(c.venue ? { location: c.venue } : {}) }, blob: true }), url = URL.createObjectURL(blob);
    const a = h('a', { href: url, download: `Gastro-Smart-${from}-${to}.pdf` }); document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(url), 60000);
  }, { ic: 'file' });
  if (c.venue && !venues.some((v) => v.id === c.venue)) c.venue = '';
  if (venue) c.venue = venue;
  load();
  return [top, head(admin ? tr('Revenue') : tr('Sales report'), admin ? tr('What customers paid you in cash') : tr('What your venues sold'), pdf), h('div', { cls: 'between wrap' }, chips, !admin && venues.length > 1 && h('div', { cls: 'pick' }, select([['', tr('All venues')], ...venues.map((v) => [v.id, v.name])], c.venue ?? '', (v) => { c.venue = v; load(); }))), own, box];
}
const compared = (now, before) => { if (!(before > 0)) return null; const p = Math.round((now - before) / before * 100); return pill(tr('%@ vs previous period', (p >= 0 ? '+' : '') + p + '%'), p >= 0 ? 'green' : 'orange'); };
const tile = (name, value, under, cls = '') => h('div', { cls: 'stat ' + cls }, h('span', null, name), h('b', null, value), under);

function sales(r, api) {
  const cash = (v) => fmt.money(v, r.currency), long = r.days.length > 62, months = {}; for (const d of r.days) months[d.day.slice(0, 7)] = (months[d.day.slice(0, 7)] ?? 0) + d.total;
  if (!r.sales) return [empty('cash', tr('No sales in this period'), tr('Sales your cameras confirm appear here.'))];
  const plot = chart(long ? Object.entries(months).map(([m, value]) => ({ name: monthOf(m), value })) : r.days.map((d) => ({ name: `${Number(d.day.slice(8))}.${Number(d.day.slice(5, 7))}.`, value: d.total })), cash);
  return [h('div', { cls: 'stats' }, tile(tr('Revenue'), cash(r.total), compared(r.total, r.previous), 'main'), tile(tr('Sales'), r.sales), tile(tr('Items sold'), Number(r.items)), tile(tr('Average sale'), cash(r.total / r.sales))),
    r.unpriced > 0 && note(tr('%@ sales had no price and count as 0.', r.unpriced), 'orange'), plot && card(h('h2', null, long ? tr('Revenue per month') : tr('Revenue per day')), plot),
    h('div', { cls: 'columns' }, card(h('h2', null, tr('Products')), r.products.slice(0, 10).map((p) => share(p.name, p.total, r.total, cash(p.total), tr('%@ sold', Number(p.items)), productArt(api, p.id, p.name))), r.products.length > 10 && note(tr('All %@ products are in the PDF.', r.products.length))),
      h('div', { cls: 'stack' }, r.venues.length > 1 && card(h('h2', null, tr('Venues')), r.venues.map((v) => share(v.name, v.total, r.total, cash(v.total), tr('%@ sales', v.sales)))), card(h('h2', null, tr('Time of day')), chart(Array.from({ length: 24 }, (_, i) => ({ name: `${i}h`, value: r.hours.find((x) => x.hour === i)?.total ?? 0 })), cash)))) ];
}
function income(r) {
  const cash = (v) => fmt.money(v, r.currency), who = (n) => n === null ? tr('Deleted customer') : n || tr('No name'), what = (k) => k === 'gift' ? tr('Free time') : k === 'cameras' ? tr('More cameras') : tr('Subscription'), plot = chart(r.months.map((m) => ({ name: monthOf(m.month), value: m.received })), cash);
  return [h('div', { cls: 'stats' }, tile(tr('Received'), cash(r.received), compared(r.received, r.previous), 'main'), tile(tr('To collect'), cash(r.open), r.overdue > 0 && pill(tr('%@ overdue', cash(r.overdue)), 'red')), tile(tr('Every month'), cash(r.monthly), pill(tr('%@ active venues', r.active_venues))), tile(tr('Waived'), cash(r.waived), r.gifts > 0 && pill(tr('%@ free periods', r.gifts)))),
    plot && card(h('h2', null, tr('Received per month')), plot),
    h('div', { cls: 'columns' }, card(h('h2', null, tr('Customers')), r.tenants.length ? r.tenants.map((t) => share(who(t.name), t.received, r.received, cash(t.received), t.open > 0 ? tr('%@ to collect', cash(t.open)) : null)) : note(tr('No payments in this period.'))),
      group(tr('Payments'), null, r.payments.length ? r.payments.slice(-12).reverse().map((p) => row({ title: p.venue, sub: [who(p.tenant), what(p.kind), fmt.day(noon(p.day))].join(' · '), value: p.status === 'paid' ? cash(p.amount) : tr('Free'), valueColor: p.status === 'paid' ? 'green' : '' })) : note(tr('No payments in this period.')), r.payments.length > 12 && note(tr('All %@ payments are in the PDF.', r.payments.length))))];
}
