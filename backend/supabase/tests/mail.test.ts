// Run by .github/workflows/backend-tests.yml. The SMTP server below speaks just enough to receive a message.
import { mailer, MailError, startsEncrypted } from '../functions/_shared/mail.ts';
import { announcementMail, boxMail, INVITE_MINUTES, inviteMail, languageOf, RESET_MINUTES, resetMail } from '../functions/_shared/mail-templates.ts';
import { spans, texts } from '../functions/_shared/mail-texts.ts';

const ok = (cond: unknown, msg: string) => { if (!cond) throw new Error(msg); };
const person = (language: string) => ({ name: 'Bar "<b>Nr. 1</b>"', email: 'owner@example.com', language, timezone: 'Europe/Belgrade' });
const silent = { id: 'x', tenant: 'Kafe <b>Nr', email: 'owner@example.com', venue: 'Central\nCafé', box: 'Main <script>x</script>', since: '2026-12-23T08:00:00Z', until: '2026-12-23T09:00:00Z', timezone: 'Europe/Belgrade' };
const link = 'https://example.com/open?t=abc&k=invite';
const news = { category: 'news', main: 'en', url: 'https://example.com', texts: { en: { title: 'Hello\nall', body: 'One <script>x</script>\n\nTwo', button: 'Open' }, sq: { title: 'Lajm', body: 'Tekst' } } };

Deno.test('every language is complete and nothing is left unfilled', () => {
  const shape = (o: object): string => JSON.stringify(Object.entries(o).map(([k, v]) => [k, typeof v === 'object' ? shape(v) : v ? 'text' : 'EMPTY']));
  ok(Object.keys(texts).join() === 'sq,en', 'same languages as private.mail_languages()');
  for (const l of Object.keys(texts)) {
    ok(shape(texts[l]) === shape(texts.en), l + ' has every text');
    ok(texts[l].invite.safetyText.includes('{days}') && texts[l].reset.soonText.includes('{minutes}') && texts[l].news.stop.includes('{contact}'), l + ' says how long and whom to write to');
    for (const m of [inviteMail(person(l), link), resetMail(person(l), link), announcementMail(person(l), { ...news, main: 'en' }, 'info@example.com'), boxMail(l, [silent], false), boxMail(l, [silent, silent], false), boxMail(l, [silent], true), boxMail(l, [silent, silent], true)]) {
      ok(!/\{\w+\}|undefined/.test(m.html.replace(/<style>[\s\S]*<\/style>/, '') + m.text + m.subject), l + ' has a gap');
      ok(!m.html.includes('<b>Nr') && !m.html.includes('<script>'), 'names and texts are never HTML');
      ok(m.html.includes('<html lang='), 'html'); ok(m.html.split('cid:icon@gastrosmart').length === 2, 'logo in the header'); ok(!m.subject.includes('\n'), 'one line');
    }
  }
  ok(INVITE_MINUTES === 7 * 24 * 60 && spans.en.days === '7 days' && RESET_MINUTES === 60 && spans.en.minutes === '60 minutes', 'the emails say how long the links really work');
  ok(announcementMail(person('sq'), news, 'x').subject === 'Lajm' && announcementMail(person('sq'), { ...news, texts: { en: news.texts.en } }, 'x').html.includes('lang="en"'), 'own language, else completely the main one');
  ok(languageOf('constructor') === 'sq' && languageOf('de') === 'sq', 'unknown language');
});

const dir = Deno.env.get('TLS_DIR')!;
async function server(login: boolean, use: (port: number, got: string[]) => Promise<void>) {
  const got: string[] = [], listener = Deno.listenTls({ port: 0, cert: Deno.readTextFileSync(dir + '/cert.pem'), key: Deno.readTextFileSync(dir + '/key.pem') });
  const loop = (async () => {
    for await (const c of listener) (async () => {
      const say = (s: string) => c.write(new TextEncoder().encode(s + '\r\n'));
      let rest = '', data = false; const buf = new Uint8Array(65536), decoder = new TextDecoder();
      await say('220 test');
      for (;;) {
        const n = await c.read(buf); if (n === null) break;
        rest += decoder.decode(buf.subarray(0, n), { stream: true });
        for (;;) {
          const end = rest.indexOf(data ? '\r\n.\r\n' : '\r\n'); if (end < 0) break;
          const line = rest.slice(0, end); rest = rest.slice(end + (data ? 5 : 2));
          if (data) { data = false; if (/^To: trial@/m.test(line)) await say('450 Trial accounts can only send emails to the administrator.'); else { got.push(line); await say('250 ok'); } }
          else if (/^EHLO/i.test(line)) await say('250-test\r\n250 AUTH PLAIN');
          else if (/^AUTH/i.test(line)) await say(login ? '235 ok' : '535 wrong');
          else if (/^MAIL FROM:<other/i.test(line)) await say('550 The sender domain is not allowed for this SMTP user.');
          else if (/^RCPT TO:<gone/i.test(line)) await say('550 no such user');
          else if (/^DATA/i.test(line)) { data = true; await say('354 go'); }
          else if (/^QUIT/i.test(line)) { await say('221 bye'); c.close(); return; }
          else await say('250 ok');
        }
      }
    })().catch(() => {});
  })().catch(() => {});
  try { await use((listener.addr as Deno.NetAddr).port, got); } finally { listener.close(); await loop; }
}
const config = (port: number) => ({ host: 'localhost', port, username: 'me@example.com', password: 'pw', from_email: 'me@example.com', from_name: 'Gastro Smart' });
const reason = async (p: Promise<void>) => { try { await p; return 'sent'; } catch (e) { return e instanceof MailError ? e.reason : 'other'; } };

Deno.test({ name: 'sends over TLS, several with one connection, and names what went wrong', sanitizeOps: false, sanitizeResources: false, fn: async () => {
  await server(true, async (port, got) => {
    const box = mailer(config(port)); await box.check();
    await box.send('a@example.com', inviteMail(person('sq'), link)); ok(await reason(box.send('gone@example.com', resetMail(person('en'), link))) === 'recipient', 'unknown recipient'); ok(await reason(box.send('trial@example.com', resetMail(person('en'), link))) === 'account', 'test account of the provider');
    await box.send('b@example.com', announcementMail(person('sq'), news, 'me@example.com')); box.close();
    ok(got.length === 2, 'two arrived'); ok(/^From: "?Gastro Smart"? <me@example.com>/m.test(got[0]) && /multipart\/alternative/.test(got[0]) && /^To: a@example.com/m.test(got[0]), got[0].slice(0, 600));
    ok(got.every((m) => /multipart\/related/.test(m) && /^Content-I[dD]: <icon@gastrosmart>/m.test(m) && /^Content-Disposition: inline/m.test(m)), 'the logo travels inside the email');
  });
  await server(true, async (port) => { const box = mailer({ ...config(port), from_email: 'other@example.org' }); let e: unknown; try { await box.send('a@example.com', inviteMail(person('en'), link)); } catch (x) { e = x; } ok(e instanceof MailError && e.reason === 'sender' && /not allowed/.test(e.said), 'sender of another domain'); box.close(); });
  ok(startsEncrypted({ port: 465, security: 'starttls' }) && !startsEncrypted({ port: 2525, security: 'tls' }) && startsEncrypted({ port: 9999, security: 'tls' }), 'encryption by port');
  await server(false, async (port) => { const box = mailer(config(port)); ok(await reason(box.check()) === 'login', 'wrong password'); box.close(); });
  const box = mailer(config(1)); ok(await reason(box.check()) === 'connection', 'nothing there'); box.close();
} });

// a real mail server program (aiosmtpd), started by the workflow
Deno.test({ name: 'STARTTLS on another port', ignore: !Deno.env.get('STARTTLS_PORT'), sanitizeOps: false, sanitizeResources: false, fn: async () => {
  const c = { ...config(Number(Deno.env.get('STARTTLS_PORT'))), security: 'tls' as const };       // chosen wrongly: 2525 is STARTTLS anyway
  const box = mailer(c); await box.check(); await box.send('a@example.com', inviteMail(person('sq'), link)); box.close();
  const wrong = mailer({ ...c, password: 'x' }); ok(await reason(wrong.check()) === 'login', 'wrong password'); wrong.close();
} });
