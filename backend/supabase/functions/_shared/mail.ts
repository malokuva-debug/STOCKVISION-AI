// Sends our emails through the SMTP server the Super Admin entered in the app (migration 0019). Supabase's own mailer is not used.
// Always encrypted: SSL/TLS from the start, or STARTTLS before the sign-in. Supabase blocks ports 25 and 587 for functions.
// @ts-types="npm:@types/nodemailer@6.4.17"
import nodemailer from 'npm:nodemailer@6.9.16';
import { ICON_CID, ICON_PNG } from './mail-icon.ts';
import { sha256 } from './join.ts';
import { INVITE_MINUTES, inviteMail, type Mail, type Person, RESET_MINUTES, resetMail } from './mail-templates.ts';

export interface MailConfig { host: string; port: number; security?: 'tls' | 'starttls'; username: string; password: string; from_email: string; from_name: string }
/** not_set_up | login | connection | sender | recipient | account | refused : what the app explains to the Super Admin. */
export class MailError extends Error { constructor(public reason: string, detail = '', cause?: unknown, public said = '') { super(`${reason} ${detail}`.trim(), { cause }); } }

export function reasonOf(e: unknown): MailError {
  if (e instanceof MailError) return e;
  const x = e as { code?: string; responseCode?: number; command?: string; response?: string };
  // taken in, but not sent: test accounts and used-up limits (MailerSend answers 450 for both)
  const account = x.code === 'EMESSAGE' && (x.responseCode === 450 || /trial|sandbox|limit|quota|approv|upgrade|administrator/i.test(x.response ?? ''));
  const reason = account ? 'account' : x.code === 'EAUTH' ? 'login' : ['ECONNECTION', 'ETIMEDOUT', 'ESOCKET', 'EDNS', 'ECONNREFUSED', 'ENOTFOUND', 'ETLS'].includes(x.code ?? '') ? 'connection' : x.code === 'EENVELOPE' ? (x.command === 'MAIL FROM' ? 'sender' : 'recipient') : 'refused';
  return new MailError(reason, `${x.code ?? ''} ${x.responseCode ?? ''}`, e, (x.response ?? '').replace(/\s+/g, ' ').slice(0, 300));       // log only the message of this one: servers may repeat the user name in theirs
}

/** Some ports have only one way to encrypt, whatever was chosen in the app. */
export const startsEncrypted = (c: Pick<MailConfig, 'port' | 'security'>) => [465, 2465].includes(c.port) ? true : [25, 587, 2525, 2587].includes(c.port) ? false : c.security !== 'starttls';
const within = async <T>(work: Promise<T>): Promise<T> => {        // a blocked port may never answer; the app waits 30 seconds
  let timer: ReturnType<typeof setTimeout> | undefined;
  try { return await Promise.race([work, new Promise<never>((_, no) => { timer = setTimeout(() => no(new MailError('connection', 'timeout')), 20_000); })]); } catch (e) { throw reasonOf(e); } finally { clearTimeout(timer); }
};

/** One connection for all messages of a request. Always call close(). */
export function mailer(c: MailConfig) {
  const transport = nodemailer.createTransport({ host: c.host, port: c.port, secure: startsEncrypted(c), requireTLS: true, auth: { user: c.username, pass: c.password }, pool: true, maxConnections: 1, connectionTimeout: 10_000, greetingTimeout: 10_000, socketTimeout: 20_000, disableFileAccess: true, disableUrlAccess: true });
  return {
    check: async () => { await within(transport.verify()); },
    send: async (to: string, m: Mail) => { await within(transport.sendMail({ from: { name: c.from_name, address: c.from_email }, to: { name: '', address: to }, subject: m.subject, html: m.html, text: m.text, attachments: [{ filename: 'gastro-smart.png', content: ICON_PNG, encoding: 'base64', cid: ICON_CID, contentType: 'image/png', contentDisposition: 'inline' }] })); },
    close: () => transport.close(),
  };
}

// deno-lint-ignore no-explicit-any
export async function mailConfig(admin: any): Promise<MailConfig> {
  const { data, error } = await admin.rpc('mail_config');
  if (error) throw new MailError('refused', error.message);
  if (!data?.password) throw new MailError('not_set_up');
  return data;
}
// deno-lint-ignore no-explicit-any
export async function person(admin: any, id: string): Promise<Person | null> { const { data } = await admin.rpc('mail_person', { p_user: id }); return data?.email ? data : null; }

/** A new link of ours (only its hash is stored). null: too many were asked for. */
// deno-lint-ignore no-explicit-any
export async function newLink(admin: any, id: string, kind: 'invite' | 'recovery', language: string, limited = false): Promise<string | null> {
  const token = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32)))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=/g, '');
  const { data, error } = await admin.rpc('mail_link_create', { p_hash: await sha256(token), p_user: id, p_kind: kind, p_minutes: kind === 'invite' ? INVITE_MINUTES : RESET_MINUTES, p_limited: limited });
  if (error) throw new MailError('refused', error.message);
  return data === true ? `${Deno.env.get('SUPABASE_URL')}/functions/v1/open?t=${token}&k=${kind}&l=${language}` : null;
}
export async function sendOne(c: MailConfig, to: string, m: Mail) { const box = mailer(c); try { await box.send(to, m); } finally { box.close(); } }
export { inviteMail, resetMail };
