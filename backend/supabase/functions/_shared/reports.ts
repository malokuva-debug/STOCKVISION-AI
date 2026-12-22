// The two revenue reports as PDF: an owner's own sales, and what Gastro Smart received for subscriptions. Numbers come from migration 0025.
import { Pdf, widthOf } from './pdf.ts';

export interface OwnerReport { from: string; to: string; business: string; currency: string; venue: string | null; total: number; sales: number; items: number; unpriced: number; previous: number;
  days: { day: string; total: number; sales: number }[]; hours: { hour: number; total: number; sales: number }[]; venues: { name: string; total: number; sales: number; items: number }[]; products: { name: string; items: number; total: number }[] }
export interface AdminReport { from: string; to: string; currency: string; received: number; payments_count: number; previous: number; waived: number; gifts: number; open: number; overdue: number; monthly: number; active_venues: number;
  months: { month: string; received: number; payments: number }[]; tenants: { name: string | null; venues: number; received: number; open: number }[];
  payments: { id: number; day: string; tenant: string | null; venue: string; kind: string; from: string; to: string; cameras: number; amount: number; status: string }[];
  to_collect: { id: number; tenant: string | null; venue: string; kind: string; amount: number; due: string; overdue: boolean }[] }
type Language = 'sq' | 'en';

const words = {
  en: { sales: 'Sales report', income: 'Subscription income', all: 'All venues', total: 'Revenue', count: 'Sales', items: 'Items sold', average: 'Average sale', before: 'vs previous period', noBefore: 'No earlier period to compare', perDay: 'Revenue per day', perMonth: 'Revenue per month', venues: 'Venues', products: 'Products', hours: 'Time of day', days: 'Day by day', months: 'Month by month',
    venue: 'Venue', product: 'Product', hour: 'Hour', day: 'Day', month: 'Month', share: 'Share', none: 'No sales in this period.', unpriced: (n: string) => `${n} sales had no price and count as 0.`, received: 'Received', open: 'To collect now', overdue: 'of it overdue', monthly: 'Every month', active: 'active venues', free: 'Waived', gifts: 'free periods given', payments: 'payments',
    incomeMonth: 'Received per month', customers: 'Customers', customer: 'Customer', toCollect: 'To collect in cash', list: 'All payments', date: 'Date', what: 'For', amount: 'Amount', due: 'Due', kinds: { month: 'Month', cameras: 'Extra cameras', gift: 'Free time' } as Record<string, string>, paid: 'Paid', waived: 'Free', deleted: 'Deleted customer', noPayments: 'No payments in this period.', openCol: 'Open',
    note: 'Internal overview. Not an invoice and not a fiscal document.', created: 'Created', page: (a: number, b: number) => `Page ${a} of ${b}`, months12: ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'], weekdays: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] },
  sq: { sales: 'Raporti i shitjeve', income: 'Të ardhurat nga abonimet', all: 'Të gjitha lokalet', total: 'Të ardhurat', count: 'Shitje', items: 'Artikuj të shitur', average: 'Shitja mesatare', before: 'ndaj periudhës së kaluar', noBefore: 'Nuk ka periudhë të mëparshme', perDay: 'Të ardhurat sipas ditëve', perMonth: 'Të ardhurat sipas muajve', venues: 'Lokalet', products: 'Produktet', hours: 'Orët e ditës', days: 'Ditë pas dite', months: 'Muaj pas muaji',
    venue: 'Lokali', product: 'Produkti', hour: 'Ora', day: 'Dita', month: 'Muaji', share: 'Pjesa', none: 'Nuk ka shitje në këtë periudhë.', unpriced: (n: string) => `${n} shitje nuk kishin çmim dhe llogariten si 0.`, received: 'Pranuar', open: 'Për t’u arkëtuar tani', overdue: 'prej tyre me vonesë', monthly: 'Çdo muaj', active: 'lokale aktive', free: 'Falur', gifts: 'periudha falas', payments: 'pagesa',
    incomeMonth: 'Pranuar sipas muajve', customers: 'Klientët', customer: 'Klienti', toCollect: 'Për t’u arkëtuar me para në dorë', list: 'Të gjitha pagesat', date: 'Data', what: 'Për', amount: 'Shuma', due: 'Afati', kinds: { month: 'Muaj', cameras: 'Kamera shtesë', gift: 'Kohë falas' } as Record<string, string>, paid: 'Paguar', waived: 'Falas', deleted: 'Klient i fshirë', noPayments: 'Nuk ka pagesa në këtë periudhë.', openCol: 'Hapur',
    note: 'Pasqyrë e brendshme. Nuk është faturë dhe as dokument fiskal.', created: 'Krijuar', page: (a: number, b: number) => `Faqja ${a} nga ${b}`, months12: ['Janar', 'Shkurt', 'Mars', 'Prill', 'Maj', 'Qershor', 'Korrik', 'Gusht', 'Shtator', 'Tetor', 'Nëntor', 'Dhjetor'], weekdays: ['Die', 'Hën', 'Mar', 'Mër', 'Enj', 'Pre', 'Sht'] },
};
const C = { navy: '#17181d', blue: '#f0b024', light: '#fdf3da', ink: '#1b1c20', dim: '#6b6e76', line: '#e6e6e9', soft: '#f6f6f7', green: '#1e8e55', orange: '#c26a05', red: '#c93838' };
const M = 40, W = Pdf.width - 2 * M, BOTTOM = Pdf.height - 52;

function number(v: number, l: Language, digits: number) {
  const [whole, part] = Math.abs(v).toFixed(digits).split('.'), sep = l === 'sq' ? '.' : ',';
  return (v < 0 ? '−' : '') + whole.replace(/\B(?=(\d{3})+$)/g, sep) + (part ? (l === 'sq' ? ',' : '.') + part : '');
}
const amounts = (v: number, l: Language) => number(v, l, Number.isInteger(Math.round(v * 1000) / 1000) ? 0 : 2);
const money = (v: number, c: string, l: Language) => c === 'EUR' && l === 'en' ? (v < 0 ? '−€' : '€') + number(Math.abs(v), l, 2) : `${number(v, l, 2)} ${c === 'EUR' ? '€' : c}`;
const date = (iso: string) => { const [y, m, d] = iso.slice(0, 10).split('-'); return `${d}.${m}.${y}`; };
/** An instant as a day at the reader's place. */
const local = (iso: string, zone: string) => { try { return date(new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(iso))); } catch { return date(iso); } };
const monthName = (ym: string, l: Language) => `${words[l].months12[Number(ym.slice(5, 7)) - 1]} ${ym.slice(0, 4)}`;

interface Column { title: string; width: number; right?: boolean; bold?: boolean }
interface Cell { text: string; color?: string; bar?: number }
class Page {
  pdf: Pdf; y = 0;
  l: Language; title: string; subject: string; period: string;
  constructor(l: Language, title: string, subject: string, period: string) { this.l = l; this.title = title; this.subject = subject; this.period = period; this.pdf = new Pdf(`${title} – ${subject} – ${period}`, l); this.next(); }
  next() {
    this.pdf.addPage();
    if (this.pdf.count === 1) {
      this.pdf.rect(0, 0, Pdf.width, 118, C.navy); this.pdf.rect(0, 118, Pdf.width, 3, C.blue); this.pdf.logo(M, 32, 52);
      this.pdf.text('Gastro', M + 66, 65, { size: 21, font: 'bold', color: '#ffffff' }); this.pdf.text('Smart', M + 66 + widthOf('Gastro ', 21, 'bold'), 65, { size: 21, font: 'bold', color: '#f5b82e' });
      this.pdf.text(this.title, Pdf.width - M, 55, { size: 15, font: 'bold', color: '#ffffff', align: 'right' }); this.pdf.text(this.period, Pdf.width - M, 76, { size: 10.5, color: '#d3d4d8', align: 'right' });
      this.pdf.text(this.subject, M, 157, { size: 20, font: 'bold', max: W }); this.y = 178;
    } else { this.pdf.rect(0, 0, Pdf.width, 5, C.blue); this.pdf.text(this.title, M, 32, { size: 9, font: 'bold', color: C.dim }); this.pdf.text(`${this.subject} · ${this.period}`, Pdf.width - M, 32, { size: 9, color: C.dim, align: 'right', max: 330 }); this.y = 50; }
  }
  room(h: number) { if (this.y + h > BOTTOM) this.next(); }
  tiles(list: { name: string; value: string; under?: string; color?: string; main?: boolean }[]) {
    const gap = 10, w = (W - gap * (list.length - 1)) / list.length;
    list.forEach((t, i) => {
      const x = M + i * (w + gap); this.pdf.rect(x, this.y, w, 74, t.main ? '#0f9d50' : C.soft, 9);
      this.pdf.text(t.name, x + 12, this.y + 20, { size: 8.5, color: t.main ? '#e4fff0' : C.dim, max: w - 24 });
      let size = 17; while (size > 9 && widthOf(t.value, size, 'bold') > w - 24) size -= 0.5;
      this.pdf.text(t.value, x + 12, this.y + 43, { size, font: 'bold', color: t.main ? '#ffffff' : C.ink });
      if (t.under) { let u = 7.5; while (u > 5.5 && widthOf(t.under, u) > w - 24) u -= 0.25; this.pdf.text(t.under, x + 12, this.y + 61, { size: u, color: t.main ? '#e4fff0' : t.color ?? C.dim, max: w - 24 }); }
    });
    this.y += 74 + 26;
  }
  heading(s: string, keep = 60) { this.room(keep + 24); this.pdf.text(s, M, this.y + 10, { size: 12.5, font: 'bold' }); this.y += 24; }
  bars(title: string, list: { name: string; value: number; label?: string }[], show: (v: number) => string) {
    const h = 118, top = Math.max(...list.map((x) => x.value), 0); if (!top || list.length < 2) return;
    const step = 10 ** Math.floor(Math.log10(top)), max = [1, 1.5, 2, 3, 4, 5, 7.5, 10].map((k) => k * step).find((x) => x >= top)!, left = Math.max(...[0, 0.5, 1].map((k) => widthOf(show(max * k), 7))) + 8, w = (W - left) / list.length, every = Math.max(1, Math.ceil(Math.max(...list.map((x) => widthOf(x.name, 7))) * 1.35 / w));
    this.heading(title, h + 30);
    for (const k of [0, 0.5, 1]) { const y = this.y + h - h * k; this.pdf.rect(M + left, y, W - left, 0.6, C.line); this.pdf.text(show(max * k), M + left - 6, y + 2.5, { size: 7, color: C.dim, align: 'right' }); }
    list.forEach((x, i) => { const b = h * x.value / max, bw = Math.min(w * 0.68, 34), bx = M + left + i * w + (w - bw) / 2; this.pdf.rect(bx, this.y + h - b, bw, b, x.value === top ? C.blue : '#f4d793', Math.min(2.5, b / 2)); if (i % every === 0) this.pdf.text(x.name, bx + bw / 2, this.y + h + 12, { size: 7, color: C.dim, align: 'center' }); });
    this.y += h + 34;
  }
  table(title: string, columns: Column[], rows: Cell[][], total?: string[]) {
    const all = columns.reduce((a, c) => a + c.width, 0), wide = columns.map((c) => c.width / all * W), H = 19;
    const line = (cells: Cell[], o: { font?: 'bold'; color?: string }) => { let x = M; cells.forEach((c, i) => {
      const col = columns[i], w = wide[i];
      if (c.bar !== undefined) { const room = w - 52; this.pdf.rect(x + 10, this.y + 7.5, room, 4, C.line, 2); this.pdf.rect(x + 10, this.y + 7.5, Math.max(c.bar > 0 ? 3 : 0, room * c.bar), 4, C.blue, 2); }
      this.pdf.text(c.text, col.right ? x + w - 8 : x + 8, this.y + 12.7, { size: 8.5, font: o.font ?? (col.bold ? 'bold' : 'regular'), color: c.color ?? o.color ?? C.ink, align: col.right ? 'right' : 'left', max: c.bar !== undefined ? undefined : w - 12 }); x += w; }); this.y += H; };
    const top = () => { this.pdf.rect(M, this.y, W, H, C.navy, 4); line(columns.map((c) => ({ text: c.title })), { font: 'bold', color: '#ffffff' }); };
    this.heading(title, H * 4); top();
    rows.forEach((r, i) => { if (this.y + H * (total && i === rows.length - 1 ? 2 : 1) > BOTTOM) { this.next(); top(); } if (i % 2) this.pdf.rect(M, this.y, W, H, C.soft); line(r, {}); });
    if (total) { this.pdf.rect(M, this.y, W, 1, C.navy); line(total.map((text) => ({ text })), { font: 'bold' }); }
    this.y += 26;
  }
  message(s: string) { this.room(20); this.pdf.text(s, M, this.y + 8, { size: 9.5, color: C.dim, max: W }); this.y += 26; }
  async save(created: string) {
    const t = words[this.l];
    for (let i = 0; i < this.pdf.count; i++) { this.pdf.text(t.note, M, Pdf.height - 24, { size: 7.5, color: C.dim }, i); this.pdf.text(`${t.created} ${created}  ·  ${t.page(i + 1, this.pdf.count)}`, Pdf.width - M, Pdf.height - 24, { size: 7.5, color: C.dim, align: 'right' }, i); }
    return await this.pdf.save();
  }
}
const change = (now: number, before: number, l: Language) => before > 0 ? `${now >= before ? '+' : '−'}${number(Math.abs((now - before) / before * 100), l, 0)}% ${words[l].before}` : words[l].noBefore;
const percent = (v: number, all: number) => ({ text: all > 0 ? `${Math.round(v / all * 100)}%` : '0%', bar: all > 0 ? Math.min(1, v / all) : 0 });

export async function ownerPdf(r: OwnerReport, l: Language, created: string): Promise<Uint8Array> {
  const t = words[l], cash = (v: number) => money(v, r.currency, l), axis = (v: number) => `${amounts(v, l)}${r.currency === 'EUR' ? ' €' : ''}`, p = new Page(l, t.sales, r.venue ?? (r.business || t.all), r.from === r.to ? date(r.from) : `${date(r.from)} – ${date(r.to)}`), long = r.days.length > 62;
  if (!r.venue && r.venues.length > 1) { p.pdf.text(t.all, M, 172, { size: 9.5, color: C.dim }); p.y += 8; } else if (r.venue && r.business && r.business !== r.venue) { p.pdf.text(r.business, M, 172, { size: 9.5, color: C.dim, max: W }); p.y += 8; }
  p.tiles([{ name: t.total, value: cash(r.total), under: change(r.total, r.previous, l), main: true }, { name: t.count, value: amounts(r.sales, l) }, { name: t.items, value: amounts(r.items, l) }, { name: t.average, value: r.sales ? cash(r.total / r.sales) : '—' }]);
  if (!r.sales) p.message(t.none);
  if (r.unpriced) p.message(t.unpriced(amounts(r.unpriced, l)));
  const months = [...Map.groupBy(r.days, (d) => d.day.slice(0, 7))].map(([m, d]) => ({ m, total: d.reduce((a, x) => a + x.total, 0), sales: d.reduce((a, x) => a + x.sales, 0) }));
  if (r.sales) {
    if (long) p.bars(t.perMonth, months.map((x) => ({ name: monthName(x.m, l).slice(0, 3), value: x.total })), axis); else p.bars(t.perDay, r.days.map((d) => ({ name: `${d.day.slice(8)}.${d.day.slice(5, 7)}.`, value: d.total })), axis);
    if (r.venues.length > 1) p.table(t.venues, [{ title: t.venue, width: 34 }, { title: t.count, width: 12, right: true }, { title: t.items, width: 16, right: true }, { title: t.share, width: 20, right: true }, { title: t.total, width: 18, right: true, bold: true }], r.venues.map((v) => [{ text: v.name }, { text: amounts(v.sales, l) }, { text: amounts(v.items, l) }, percent(v.total, r.total), { text: cash(v.total) }]), ['', amounts(r.sales, l), amounts(r.items, l), '', cash(r.total)]);
    p.table(t.products, [{ title: t.product, width: 42 }, { title: t.items, width: 17, right: true }, { title: t.share, width: 23, right: true }, { title: t.total, width: 18, right: true, bold: true }], r.products.map((x) => [{ text: x.name }, { text: amounts(x.items, l) }, percent(x.total, r.total), { text: cash(x.total) }]), ['', amounts(r.items, l), '', cash(r.total)]);
    p.table(t.hours, [{ title: t.hour, width: 42 }, { title: t.count, width: 17, right: true }, { title: t.share, width: 23, right: true }, { title: t.total, width: 18, right: true, bold: true }], r.hours.map((h) => [{ text: `${String(h.hour).padStart(2, '0')}:00 – ${String((h.hour + 1) % 24).padStart(2, '0')}:00` }, { text: amounts(h.sales, l) }, percent(h.total, r.total), { text: cash(h.total) }]));
    if (long) p.table(t.months, [{ title: t.month, width: 50 }, { title: t.count, width: 25, right: true }, { title: t.total, width: 25, right: true, bold: true }], months.map((x) => [{ text: monthName(x.m, l) }, { text: amounts(x.sales, l) }, { text: cash(x.total) }]), ['', amounts(r.sales, l), cash(r.total)]);
    if (r.days.length > 1) p.table(t.days, [{ title: t.day, width: 50 }, { title: t.count, width: 25, right: true }, { title: t.total, width: 25, right: true, bold: true }], (long ? r.days.filter((d) => d.sales) : r.days).map((d) => [{ text: `${t.weekdays[new Date(d.day + 'T12:00:00Z').getUTCDay()]}, ${date(d.day)}`, color: d.sales ? undefined : C.dim }, { text: amounts(d.sales, l), color: d.sales ? undefined : C.dim }, { text: cash(d.total), color: d.sales ? undefined : C.dim }]), ['', amounts(r.sales, l), cash(r.total)]);
  }
  return await p.save(created);
}

export async function adminPdf(r: AdminReport, l: Language, created: string, zone: string): Promise<Uint8Array> {
  const t = words[l], cash = (v: number) => money(v, r.currency, l), axis = (v: number) => `${amounts(v, l)}${r.currency === 'EUR' ? ' €' : ''}`, p = new Page(l, t.income, 'Gastro Smart', r.from === r.to ? date(r.from) : `${date(r.from)} – ${date(r.to)}`), who = (s: string | null) => s === null ? t.deleted : s || '—';
  p.tiles([{ name: t.received, value: cash(r.received), under: change(r.received, r.previous, l), main: true }, { name: t.open, value: cash(r.open), under: r.overdue > 0 ? `${cash(r.overdue)} ${t.overdue}` : undefined, color: C.red }, { name: t.monthly, value: cash(r.monthly), under: `${r.active_venues} ${t.active}` }, { name: t.free, value: cash(r.waived), under: r.gifts ? `${r.gifts} ${t.gifts}` : undefined }]);
  p.bars(t.incomeMonth, r.months.map((m) => ({ name: r.months.length > 6 ? monthName(m.month, l).slice(0, 3) : monthName(m.month, l), value: m.received })), axis);
  if (r.tenants.length) p.table(t.customers, [{ title: t.customer, width: 38 }, { title: t.venues, width: 12, right: true }, { title: t.share, width: 18, right: true }, { title: t.openCol, width: 15, right: true }, { title: t.received, width: 24, right: true, bold: true }], r.tenants.map((x) => [{ text: who(x.name), color: x.name === null ? C.dim : undefined }, { text: String(x.venues) }, percent(x.received, r.received), { text: x.open > 0 ? cash(x.open) : '—', color: x.open > 0 ? C.orange : C.dim }, { text: cash(x.received) }]), ['', '', '', cash(r.open), cash(r.received)]);
  if (r.months.length > 1) p.table(t.months, [{ title: t.month, width: 50 }, { title: t.payments[0].toUpperCase() + t.payments.slice(1), width: 25, right: true }, { title: t.received, width: 25, right: true, bold: true }], r.months.map((m) => [{ text: monthName(m.month, l) }, { text: String(m.payments) }, { text: cash(m.received) }]), ['', String(r.payments_count), cash(r.received)]);
  if (r.to_collect.length) p.table(t.toCollect, [{ title: 'Nr.', width: 9 }, { title: t.customer, width: 28 }, { title: t.venue, width: 25 }, { title: t.what, width: 18 }, { title: t.due, width: 14, right: true }, { title: t.amount, width: 16, right: true, bold: true }], r.to_collect.map((x) => [{ text: String(x.id), color: C.dim }, { text: who(x.tenant) }, { text: x.venue }, { text: t.kinds[x.kind] ?? x.kind }, { text: local(x.due, zone), color: x.overdue ? C.red : undefined }, { text: cash(x.amount) }]), ['', '', '', '', '', cash(r.open)]);
  if (r.payments.length) p.table(t.list, [{ title: t.date, width: 13 }, { title: 'Nr.', width: 9 }, { title: t.customer, width: 22 }, { title: t.venue, width: 20 }, { title: t.what, width: 32 }, { title: t.amount, width: 15, right: true, bold: true }], r.payments.map((x) => [{ text: date(x.day) }, { text: String(x.id), color: C.dim }, { text: who(x.tenant), color: x.tenant === null ? C.dim : undefined }, { text: x.venue }, { text: `${t.kinds[x.kind] ?? x.kind} ${local(x.from, zone).slice(0, 6)}–${local(x.to, zone)}` }, x.status === 'paid' ? { text: cash(x.amount) } : { text: t.waived, color: C.dim }]), ['', '', '', '', '', cash(r.received)]);
  else p.message(t.noPayments);
  return await p.save(created);
}
