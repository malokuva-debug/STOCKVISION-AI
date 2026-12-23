// Tells every Super Admin by email when a recorder box has been silent for ten minutes, and when it is back. Once each; what was not sent is tried again at the next run.
import { mailConfig, mailer, MailError } from './mail.ts';
import { type BoxAlert, boxMail } from './mail-templates.ts';
interface Due { language?: string; people: string[]; offline: BoxAlert[]; back: BoxAlert[] }
// deno-lint-ignore no-explicit-any
export async function sendBoxAlerts(db: any): Promise<void> {
  const { data, error } = await db.rpc('gateway_alerts_due');
  if (error) throw new Error(error.message);
  const due = data as Due;
  if (!due.people.length || !(due.offline.length + due.back.length)) return;
  let c; try { c = await mailConfig(db); } catch (e) { if (e instanceof MailError && e.reason === 'not_set_up') return; throw e; }      // the app still shows them
  const box = mailer(c), language = due.language ?? 'sq'; let sent = 0;
  try {
    for (const [list, back] of [[due.offline, false], [due.back, true]] as const) {
      if (!list.length) continue;
      let arrived = 0;
      for (const to of due.people) try { await box.send(to, boxMail(language, list, back)); arrived++; } catch (e) { console.error('box alert:', e instanceof MailError ? e.reason : 'failed'); }
      if (!arrived) continue;
      sent++; const ids = list.map((x) => x.id), { error: markError } = await db.rpc('gateway_alerts_told', { p_offline: back ? [] : ids, p_back: back ? ids : [] });
      if (markError) console.error('gateway_alerts_told', markError.message);
    }
  } finally { box.close(); }
  if (sent) console.log('box alerts sent');
}
