// The emails: invitation, password reset, announcement, and the box alert for the Super Admin. One design, every text from mail-texts.ts.
import { ICON_CID } from './mail-icon.ts';
import { type MailTexts, spans, texts } from './mail-texts.ts';

export const INVITE_MINUTES = 7 * 24 * 60, RESET_MINUTES = 60;      // must match `spans` in mail-texts.ts
export interface Mail { subject: string; html: string; text: string }
export interface Person { name: string; email: string; language: string; timezone?: string }
export interface AnnouncementText { title: string; body: string; intro?: string; highlight?: string; button?: string }
export interface Announcement { category: string; main: string; url?: string; image?: string; texts: Record<string, AnnouncementText> }

const BRAND = 'Gastro Smart';
export const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
const oneLine = (s: string) => s.replace(/\s+/g, ' ').trim();
const brandHtml = `<strong style="color:#1b1c20;">${BRAND}</strong>`;
/** Fills {brand} and the like. Values are escaped by the caller when the result is HTML. */
const fill = (s: string, values: Record<string, string> = {}) => s.replace(/\{(\w+)\}/g, (_, k) => k === 'brand' ? values.brand ?? BRAND : values[k] ?? '');
export const languageOf = (code: string) => Object.hasOwn(texts, code) ? code : 'sq';
export function when(at: Date, language: string, timezone = 'UTC', withTime = true): string {
  const options: Intl.DateTimeFormatOptions = withTime ? { dateStyle: 'long', timeStyle: 'short' } : { dateStyle: 'long' };
  for (const [l, z] of [[language, timezone], ['en', timezone], ['en', 'UTC']]) try { return new Intl.DateTimeFormat(l === 'en' ? 'en-GB' : l, { ...options, timeZone: z }).format(at) + (withTime && z === 'UTC' ? ' UTC' : ''); } catch { /* unknown to this server: next */ }
  return at.toISOString();
}

const style = `
@keyframes gradientMove {0%{background-position:0% 50%}50%{background-position:100% 50%}100%{background-position:0% 50%}}
@keyframes glow {0%,100%{box-shadow:0 0 15px rgba(245,184,46,.25)}50%{box-shadow:0 0 32px rgba(245,184,46,.65)}}
@keyframes float {0%,100%{transform:translateY(0)}50%{transform:translateY(-8px)}}
@keyframes fadeIn {from{opacity:0;transform:translateY(12px)}to{opacity:1;transform:translateY(0)}}
.animated-gradient {background:linear-gradient(120deg,#0e0f12,#1d1e23,#4a3710,#17181c,#0e0f12);background-size:300% 300%;animation:gradientMove 10s ease infinite}
.animated-button {animation:glow 3s ease-in-out infinite;transition:transform .2s ease}
.animated-button:hover {transform:translateY(-2px) scale(1.02)}
.floating-icon {animation:float 4s ease-in-out infinite}
.content {animation:fadeIn .8s ease-out both}
@media (prefers-reduced-motion:reduce) {*,*::before,*::after {animation:none!important;transition:none!important}}
@media only screen and (max-width:600px) {
  .email-wrapper {padding:12px!important}
  .main-card {padding:28px 22px!important}
  .hero-title {font-size:30px!important}
  .announcement-image {width:100%!important;height:auto!important}
}`;

function page(language: string, o: { title: string; preview: string; body: string; footer: string }): string {
  const t = texts[language], rtl = language === 'ar', start = rtl ? 'right' : 'left', end = rtl ? 'left' : 'right';
  const html = `<!DOCTYPE html>
<html lang="${language}" dir="${rtl ? 'rtl' : 'ltr'}">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta name="color-scheme" content="light">
<title>${esc(o.title)}</title>
<style>${style}
</style>
</head>
<body style="margin:0;padding:0;background:#0e0f12;font-family:Arial,Helvetica,sans-serif;color:#1b1c20;">
<div style="display:none;font-size:1px;color:#0e0f12;max-height:0;max-width:0;opacity:0;overflow:hidden;">${esc(o.preview)}</div>
<table width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#0e0f12;">
<tr><td align="center" class="email-wrapper" style="padding:40px 16px;">
<table width="100%" cellpadding="0" cellspacing="0" border="0" dir="${rtl ? 'rtl' : 'ltr'}" style="max-width:600px;">

<tr><td class="animated-gradient" align="${start}" style="background-color:#1d1e23;background-image:linear-gradient(120deg,#0e0f12,#1d1e23,#4a3710,#0e0f12);border-radius:20px 20px 0 0;padding:34px 35px;">
<table cellpadding="0" cellspacing="0"><tr>
<td valign="middle" style="padding-${end}:14px;"><img src="cid:${ICON_CID}" alt="" width="60" height="60" class="floating-icon" style="display:block;width:60px;height:60px;border:0;"></td>
<td valign="middle"><div dir="ltr" style="font-size:27px;font-weight:800;letter-spacing:-1px;color:#ffffff;text-align:${start};">Gastro <span style="color:#f5b82e;">Smart</span></div>
<div style="font-size:9px;letter-spacing:3px;color:#d9c08a;margin-top:5px;">${esc(t.tagline)}</div></td>
</tr></table>
</td></tr>

<tr><td class="main-card" align="${start}" style="background:#ffffff;padding:42px 42px 36px;">
<div class="content">
${o.body}
</div>
</td></tr>

<tr><td style="background:#17181c;padding:27px 30px;border-radius:0 0 20px 20px;text-align:center;">
<div dir="ltr" style="font-size:18px;font-weight:bold;color:#ffffff;">Gastro <span style="color:#f5b82e;">Smart</span></div>
<div style="font-size:11px;color:#a2a4ac;margin-top:8px;">${esc(t.slogan)}</div>
<div style="height:1px;background:#33353c;margin:21px 0;"></div>
<div style="font-size:11px;color:#a2a4ac;line-height:1.8;">${o.footer}</div>
<div style="font-size:10px;color:#7d8088;margin-top:17px;">© ${new Date().getUTCFullYear()} ${BRAND}. ${esc(t.rights)}</div>
</td></tr>

</table>
</td></tr>
</table>
</body>
</html>`;
  return rtl ? html.replace(/letter-spacing:[^;"]+;/g, '') : html;     // spacing tears Arabic letters apart
}

const label = (s: string) => `<div style="display:inline-block;padding:8px 13px;background:#fdf3da;border-radius:30px;color:#8a5b05;font-size:11px;font-weight:bold;letter-spacing:1px;">${esc(s)}</div>`;
const headline = (one: string, two: string) => `<h1 class="hero-title" style="font-size:39px;line-height:1.15;letter-spacing:-1.5px;color:#17181c;margin:24px 0 16px;">${esc(one)}<br><span style="color:#a86f06;">${esc(two)}</span></h1>`;
const button = (language: string, text: string, link: string) => `<table width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<a href="${esc(link)}" class="animated-button" style="display:inline-block;background:#f5b82e;background-image:linear-gradient(110deg,#fbc84a,#eba91c);color:#17120a;text-decoration:none;font-size:16px;font-weight:bold;padding:19px 32px;border-radius:12px;text-align:center;letter-spacing:.2px;">${esc(text)} &nbsp; ${language === 'ar' ? '←' : '→'}</a>
</td></tr></table>`;
const notice = (title: string, html: string, rtl: boolean) => `<table width="100%" cellpadding="0" cellspacing="0" style="background:#fff8e9;border:1px solid #f5e4bd;border-radius:12px;"><tr>
<td width="42" valign="top" style="padding:${rtl ? '17px 17px 17px 0' : '17px 0 17px 17px'};font-size:21px;">⏱</td>
<td style="padding:${rtl ? '17px 8px 17px 17px' : '17px 17px 17px 8px'};"><div style="font-size:13px;font-weight:bold;color:#80550b;margin-bottom:5px;">${esc(title)}</div>
<div style="font-size:12px;line-height:1.7;color:#826d49;">${html}</div></td></tr></table>`;
const fallbackLink = (text: string, link: string) => `<p style="font-size:11px;line-height:1.7;color:#85888f;margin-top:27px;">${esc(text)}<br><a href="${esc(link)}" dir="ltr" style="color:#a86f06;word-break:break-all;">${esc(link)}</a></p>`;
const hello = (t: MailTexts, name: string) => `${esc(t.hello)} <strong style="color:#1b1c20;">${esc(name)}</strong>,`;

export function inviteMail(p: Person, link: string): Mail {
  const language = languageOf(p.language), all = texts[language], t = all.invite, days = spans[language].days, rtl = language === 'ar';
  const row = (mark: string, s: string, strong = false) => `<tr><td width="28" valign="top" style="font-size:17px;color:#b67a08;padding-bottom:9px;">${mark}</td><td style="font-size:13px;color:${strong ? '#1b1c20;font-weight:bold' : '#5b5e66'};padding-bottom:9px;">${esc(s)}</td></tr>`;
  const body = `${label('✦   ' + t.label)}
${headline(t.title1, fill(t.title2))}
<p style="font-size:16px;line-height:1.8;color:#5b5e66;margin:0 0 24px;">${hello(all, p.name)}<br><br>${fill(esc(t.intro), { brand: brandHtml })}</p>
<table width="100%" cellpadding="0" cellspacing="0" style="background:#f7f7f8;border:1px solid #e6e6e9;border-radius:14px;margin:25px 0;"><tr><td style="padding:20px;">
<div style="font-size:13px;font-weight:bold;color:#1b1c20;margin-bottom:12px;">${esc(t.almost)}</div>
<table width="100%" cellpadding="0" cellspacing="0">${row('✓', t.created)}${row('✓', t.registered)}${row(rtl ? '←' : '→', t.next, true)}</table>
</td></tr></table>
<p style="font-size:15px;line-height:1.7;color:#5b5e66;text-align:center;margin:28px 0 20px;">${esc(t.ready)}</p>
${button(language, t.button, link)}
<p style="font-size:12px;color:#85888f;line-height:1.7;text-align:center;margin:18px 0 28px;">${esc(t.under)}</p>
${notice(t.safety, fill(esc(t.safetyText), { days: `<strong>${days}</strong>` }), rtl)}
${fallbackLink(t.fallback, link)}`;
  return { subject: fill(t.subject), html: page(language, { title: fill(t.subject), preview: fill(t.preview), body, footer: `${esc(t.auto)}<br>${esc(t.noReply)}` }),
    text: [`${all.hello} ${p.name},`, fill(t.intro), t.next, link, t.under, fill(t.safetyText, { days }), BRAND].join('\n\n') };
}

export function resetMail(p: Person, link: string, at = new Date()): Mail {
  const language = languageOf(p.language), all = texts[language], t = all.reset, minutes = spans[language].minutes, time = when(at, language, p.timezone);
  const body = `${label(t.label)}
${headline(t.title1, t.title2)}
<p style="font-size:15px;line-height:1.8;color:#5b5e66;">${hello(all, p.name)}<br><br>${fill(esc(t.intro))}<br><br>${esc(t.ifYou)}</p>
<table width="100%" cellpadding="0" cellspacing="0" style="background:#f7f7f8;border:1px solid #e6e6e9;border-radius:14px;margin:26px 0;"><tr><td style="padding:20px;">
<div style="font-size:13px;font-weight:bold;color:#1b1c20;margin-bottom:8px;">${esc(t.box)}</div>
<div style="font-size:12px;line-height:1.7;color:#686b73;">${esc(t.account)} <strong dir="ltr">${esc(p.email)}</strong><br>${esc(t.time)} ${esc(time)}</div>
</td></tr></table>
<p style="font-size:15px;color:#5b5e66;text-align:center;margin:28px 0 20px;">${esc(t.ready)}</p>
${button(language, t.button, link)}
<p style="font-size:12px;color:#85888f;line-height:1.7;text-align:center;margin:18px 0 28px;">${esc(t.under)}</p>
${notice(t.soon, fill(esc(t.soonText), { minutes: `<strong>${minutes}</strong>` }), language === 'ar')}
<p style="font-size:12px;line-height:1.7;color:#686b73;margin:25px 0 10px;"><strong>${esc(t.notYou)}</strong><br>${esc(t.notYouText)}</p>
${fallbackLink(t.fallback, link)}`;
  return { subject: fill(t.subject), html: page(language, { title: fill(t.subject), preview: fill(t.preview), body, footer: `${esc(t.auto)}<br>${esc(all.invite.noReply)}` }),
    text: [`${all.hello} ${p.name},`, fill(t.intro), t.ifYou, link, fill(t.soonText, { minutes }), `${t.notYou} ${t.notYouText}`, BRAND].join('\n\n') };
}

/** Plain text of the Super Admin to paragraphs. Nothing in it is taken as HTML. */
const paragraphs = (s: string) => esc(s.trim()).split(/\n\s*\n/).map((p) => `<p style="margin:0 0 16px;">${p.replace(/\n/g, '<br>')}</p>`).join('\n');

/** In the customer's language when it was written in it, otherwise completely in the main language. */
export function announcementMail(p: Person, a: Announcement, contact: string, at = new Date()): Mail {
  const wanted = languageOf(p.language), language = Object.hasOwn(a.texts, wanted) ? wanted : languageOf(a.main), all = texts[language], t = all.news, x = a.texts[language], rtl = language === 'ar';
  const kind = (t as unknown as Record<string, string>)[['news', 'feature', 'maintenance', 'important', 'offer'].includes(a.category) ? a.category : 'news'];
  const body = `${label(kind)}
<h1 class="hero-title" style="font-size:37px;line-height:1.18;letter-spacing:-1.3px;color:#17181c;margin:23px 0 12px;">${esc(oneLine(x.title))}</h1>
<p style="font-size:12px;color:#93969d;margin:0 0 25px;">${esc(when(at, language, p.timezone, false))}</p>
${a.image ? `<img src="${esc(a.image)}" alt="" width="516" class="announcement-image" style="display:block;width:100%;max-width:516px;height:auto;border-radius:14px;margin:0 0 6px;">` : ''}
<p style="font-size:15px;line-height:1.8;color:#5b5e66;margin:20px 0;">${hello(all, p.name)}${x.intro?.trim() ? `<br><br>${esc(x.intro.trim()).replace(/\n/g, '<br>')}` : ''}</p>
<div style="font-size:14px;line-height:1.9;color:#5b5e66;">${paragraphs(x.body)}</div>
${x.highlight?.trim() ? `<table width="100%" cellpadding="0" cellspacing="0" style="background:#f7f7f8;border:1px solid #e6e6e9;border-radius:12px;margin:22px 0;"><tr><td style="padding:18px 20px;font-size:14px;line-height:1.7;font-weight:bold;color:#1b1c20;">${esc(x.highlight.trim()).replace(/\n/g, '<br>')}</td></tr></table>` : ''}
${x.button?.trim() && a.url ? `<div style="margin:28px 0;">${button(language, x.button.trim(), a.url)}</div>` : ''}
<p style="font-size:14px;line-height:1.8;color:#5b5e66;margin:30px 0 0;">${esc(fill(t.thanks))}<br><br><strong style="color:#1b1c20;">${esc(fill(t.team))}</strong><br>${esc(all.slogan)}</p>`;
  const why = fill(t.why), stop = fill(t.stop, { contact });
  return { subject: oneLine(x.title), html: page(language, { title: oneLine(x.title), preview: oneLine(x.intro?.trim() || x.body).slice(0, 140), body, footer: `${esc(why)}<br>${esc(stop)}` }),
    text: [`${all.hello} ${p.name},`, x.intro?.trim(), x.body.trim(), x.highlight?.trim(), x.button?.trim() && a.url ? `${x.button.trim()}: ${a.url}` : '', fill(t.team), `${why} ${stop}`].filter(Boolean).join('\n\n') };
}

export interface BoxAlert { id: string; tenant: string | null; email: string; venue: string; box: string; since: string; until?: string; timezone: string }
/** For the Super Admin: recorder boxes that went silent, or are back. */
export function boxMail(wanted: string, list: BoxAlert[], back: boolean): Mail {
  const language = languageOf(wanted), all = texts[language], t = all.box, at = (iso: string, b: BoxAlert) => when(new Date(iso), language, b.timezone);
  const subject = oneLine(fill(list.length > 1 ? (back ? t.onMany : t.offMany) : (back ? t.on : t.off), { venue: list[0].venue, n: String(list.length) }));
  const facts = (b: BoxAlert): [string, string][] => [[t.box, b.box], ...(back ? [[t.from, at(b.since, b)], [t.until, b.until ? at(b.until, b) : '']] : [[t.since, at(b.since, b)]]) as [string, string][], [t.contact, [b.tenant, b.email].filter(Boolean).join(' · ')]];
  const cards = list.map((b) => `<table width="100%" cellpadding="0" cellspacing="0" style="background:#f7f7f8;border:1px solid #e6e6e9;border-radius:14px;margin:0 0 14px;"><tr><td style="padding:20px;">
<div style="font-size:17px;font-weight:bold;color:#1b1c20;margin-bottom:8px;">${esc(b.venue)}</div>
<div style="font-size:13px;line-height:1.8;color:#5b5e66;">${facts(b).map(([k, v]) => `${esc(k)} <strong style="color:#1b1c20;">${esc(v)}</strong>`).join('<br>')}</div>
</td></tr></table>`).join('\n');
  const body = `${label(back ? t.labelBack : t.label)}
${list.length > 1 ? `<h1 class="hero-title" style="font-size:34px;line-height:1.2;letter-spacing:-1px;color:#17181c;margin:24px 0 16px;">${esc(subject)}</h1>` : headline(back ? t.back1 : t.title1, back ? t.back2 : t.title2)}
<p style="font-size:15px;line-height:1.8;color:#5b5e66;margin:0 0 22px;">${esc(back ? t.introBack : t.intro)}</p>
${cards}
${back ? '' : notice(t.check, `${esc(t.checkText)}<br>${esc(t.lost)}`, false)}`;
  return { subject, html: page(language, { title: subject, preview: back ? t.introBack : t.intro, body, footer: esc(t.auto) }),
    text: [subject, back ? t.introBack : t.intro, ...list.map((b) => [b.venue, ...facts(b).map(([k, v]) => `${k} ${v}`)].join('\n')), back ? '' : `${t.check}: ${t.checkText} ${t.lost}`, BRAND].filter(Boolean).join('\n\n') };
}
