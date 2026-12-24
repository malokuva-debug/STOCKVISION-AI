// The employee's screens: only the venue they were invited to, only what the owner allowed.
import { Api, ApiError, dialog, empty, fmt, go, group, h, head, icon, LANGUAGES, lang, picture, pill, productArt, row, shell, store, tr } from './core.js';
import { activitiesPage, activityList, activityPage, cameraState, noActivities } from './activities.js';
import { languagePage, PERMISSIONS, permissionName } from './owner.js';

export function employeeApp(root, session, signOut) {
  const api = new Api(session.token), can = (p) => session.permissions.includes(p), filter = {};
  let ended = false;
  const end = () => { if (ended) return; ended = true; const d = dialog(tr('Your sign-in has ended'), h('p', null, tr('Sign in again with your email and PIN. If that does not work, ask the owner of the venue.')), h('button', { cls: 'button wide', onclick: signOut }, tr('Sign in again'))); d.addEventListener('close', signOut); };
  // Every page first asks whether the owner still lets this person in.
  const guarded = (page) => async (...a) => {
    if (session.until <= Date.now()) { end(); return ''; }
    try { const v = (await api.rows('locations', { select: 'name,address', id: 'eq.' + session.location.id }))[0]; if (!v) { end(); return ''; } return await page(v, ...a); } catch (e) { if (e instanceof ApiError && e.status === 401) { end(); return ''; } throw e; }
  };
  const pages = {
    home: guarded(async (v) => {
      const recent = can('activities.view') ? await api.activities({}, 30) : [], open = recent.filter((a) => a.classification !== 'confirmed_sale' && a.status !== 'resolved');
      return [h('div', { cls: 'cover' }, picture(api, session.location.id + '/venue.jpg', 'fill'), h('div', { cls: 'shade' }), h('div', { cls: 'words' }, h('div', null, h('b', null, v.name), v.address && h('small', null, v.address)))), head(fmt.greeting(session.employee?.name), null, pill(tr('Employee'), 'blue')),
        can('activities.view') ? [h('div', { cls: 'between' }, h('h2', null, tr('To review')), h('a', { cls: 'link', href: '#/activities' }, tr('View All'))), open.length ? activityList(open.slice(0, 5), api) : empty('shield', tr('All clear'), tr('Nothing needs your attention right now.'))] : empty('key', tr('You are signed in'), tr('The owner decides what you can see here.'))];
    }),
    ...(can('activities.view') ? { activities: guarded(() => activitiesPage(api, filter, null)()), activity: guarded((_, id) => activityPage(api, can)(id)) } : {}),
    ...(can('camera.view') ? { cameras: guarded(async (v) => {
      const list = (await api.cameras(session.location.id)).filter((c) => c.kind !== 'phone');
      return [head(tr('Camera'), v.name), list.length ? h('div', { cls: 'rows' }, list.map((c) => { const [t, color] = cameraState(c); return row({ dot: color || 'gray', title: c.name, sub: c.last_seen_at ? `${tr('Last picture')} ${fmt.ago(c.last_seen_at)}` : tr('Never'), value: t, valueColor: color }); })) : empty('video', tr('No cameras yet'), tr('Cameras of this venue appear here once they are connected.'))];
    }) } : {}),
    ...(can('inventory.view') ? { products: guarded(async () => {
      const list = await api.rows('products', { select: 'id,name,location_products(selling_price)', is_active: 'eq.true', order: 'name.asc' }).then((l) => l.filter((p) => p.location_products.some((x) => x.selling_price !== null)));
      return [head(tr('Products'), tr('%d products', list.length)), list.length ? h('div', { cls: 'goods' }, list.map((p) => h('div', { cls: 'good' }, productArt(api, p.id, p.name), h('b', null, p.name), h('span', null, p.location_products.find((x) => x.selling_price !== null)?.selling_price?.toFixed(2) ?? '—')))) : empty('cup', tr('No products yet'), tr('The owner adds the products of this venue.'))];
    }) } : {}),
    account: guarded(async (v) => [h('div', { cls: 'row boxed' }, h('span', { cls: 'letter' }, (session.employee?.name ?? session.email ?? '?').slice(0, 1).toUpperCase()), h('span', { cls: 'grow' }, h('b', null, session.employee?.name ?? session.email ?? tr('Employee')), h('small', null, v.name))),
      group(tr('What you can do'), null, PERMISSIONS.filter(can).map((p) => row({ ic: 'check', color: 'green', title: permissionName(p) }))),
      group(tr('General'), tr('Signed in until %@', fmt.time(session.until)), row({ ic: 'globe', color: 'green', title: tr('Language'), value: LANGUAGES.find(([c]) => c === lang())[1], to: 'language' }), row({ ic: 'out', color: 'red', title: tr('Sign out'), danger: true, run: signOut }))]),
    language: languagePage('account', tr('Account')),
  };
  if (pages.activity) pages.activity.tab = 'activities'; pages.language.tab = 'account';
  return shell(root, { title: session.location.name, start: 'home', live: ['home', 'activities', 'cameras'], pages, tabs: [['home', tr('Home'), 'home'], can('activities.view') && ['activities', tr('Activities'), 'pulse'], can('camera.view') && ['cameras', tr('Camera'), 'video'], can('inventory.view') && ['products', tr('Products'), 'cup'], ['account', tr('Account'), 'person']].filter(Boolean) });
}
