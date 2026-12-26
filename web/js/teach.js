// Teaching the cameras a product: a few pictures of it full, empty and half full. The recorder box compares what it sees with them.
import { ApiError, action, back, card, confirm, dialog, empty, errorBar, field, forgetPicture, go, h, hasProductPhoto, head, icon, loadPicture, message, note, photoButton, pill, productArt, readPhoto, removeProductPhoto, saveProductPhoto, toast, toggle, tr } from './core.js';

/** { allowed, products: { id: { full, half, empty, ready } }, boxes, boxes_ready }. Not allowed when the server says so or does not know it yet. */
export const teaching = (api, owner = api.owner) => api.rpc('teach_overview', { p_owner: owner }).catch(() => ({ allowed: false }));
/** The small sign on a product. */
export const taughtSign = (t, id) => t?.allowed && h('i', { cls: 'taught ' + (t.products[id]?.ready ? 'green' : 'orange'), title: t.products[id]?.ready ? tr('The camera knows this product') : tr('The camera does not know this product yet') }, icon(t.products[id]?.ready ? 'check' : 'camera'));

const STATES = () => [['full', tr('Full'), 10, tr('As it is served: closed or freshly poured, with the empty glass next to it if you serve it like that.')], ['empty', tr('Empty'), 5, tr('As it comes back. Without these pictures an empty bottle would count as a sale.')], ['half', tr('Half full'), 5, tr('Optional, helps when guests drink at the counter.')]];
export async function teachDialog(api, owner, product, done) {
  let list; try { list = await api.rpc('teach_pictures', { p_product: product.id }); } catch (e) { toast(message(e)); return; }
  const body = h('div', { cls: 'stack' }), problem = h('div'); let busy = '';
  const of = (s) => list.filter((x) => x.state === s), ready = () => of('full').length >= 5 && of('empty').length >= 3;
  const add = async (state, files) => {
    problem.replaceChildren(); let n = 0;
    try {
      for (const f of files) {
        busy = state; draw(++n, files.length);
        const jpeg = await readPhoto(f, 1000); if (!jpeg) { problem.replaceChildren(errorBar(tr('This image could not be read.'))); continue; }
        const path = `${owner}/products/${product.id}/${crypto.randomUUID()}.jpg`, file = '/storage/v1/object/reference-images/' + path;
        await api.send('POST', file, { body: jpeg, type: 'image/jpeg' });
        try { list.push({ id: await api.rpc('teach_add', { p_product: product.id, p_path: path, p_state: state }), path, state }); }
        catch (e) { api.send('DELETE', file).catch(() => {}); throw e; }
      }
    } catch (e) { problem.replaceChildren(errorBar(e instanceof ApiError && /enough pictures/.test(e.message) ? tr('That is enough: 40 pictures are the limit.') : e)); }
    busy = ''; draw();
  };
  const remove = async (x) => { try { await api.rpc('teach_remove', { p_id: x.id }); list = list.filter((y) => y !== x); forgetPicture(x.path); draw(); api.send('DELETE', '/storage/v1/object/reference-images/' + x.path).catch(() => {}); } catch (e) { problem.replaceChildren(errorBar(e)); } };
  const thumb = (x) => { const b = h('div', { cls: 'thumb' }, h('button', { type: 'button', 'aria-label': tr('Delete'), onclick: () => remove(x) }, icon('x'))); loadPicture(api, x.path).then((u) => { if (u) b.prepend(h('img', { src: u, alt: '' })); }); return b; };
  const section = ([state, name, goal, hint]) => {
    const have = of(state), input = h('input', { type: 'file', accept: 'image/*', multiple: true, cls: 'hidden', 'data-state': state, onchange: () => { const f = [...input.files]; input.value = ''; if (f.length) add(state, f); } });
    return h('div', { cls: 'teach' }, h('div', { cls: 'between' }, h('b', null, name), pill(tr('%@ of %@', have.length, goal), have.length >= goal ? 'green' : state === 'half' ? '' : 'orange')), h('small', null, hint), have.length > 0 && h('div', { cls: 'thumbs' }, have.map(thumb)),
      h('label', { cls: 'button small quiet' + (busy ? ' off' : '') }, icon('camera'), h('span', null, busy === state ? tr('Saving…') : tr('Add pictures')), !busy && input));
  };
  const draw = () => body.replaceChildren(ready() ? h('div', { cls: 'known' }, icon('check'), h('span', null, tr('The camera can recognise this product. The recorder box loads new pictures within a minute.'))) : note(tr('Needed: at least 5 full and 3 empty. Better 10 and 5.')), ...STATES().map(section));
  draw();
  const d = dialog(tr('Teach the camera: %@', product.name), h('p', null, tr('Take them where the camera looks, from its side and height. Turn the product a little for every picture and show the label. Only this product in the picture.')), body, problem, action(tr('Done'), () => d.close(), { cls: 'wide' }));
  d.addEventListener('close', () => done?.());
}

// ----- the library: default products, made once by the Super Admin, chosen by every venue. Its pictures live under library/products. -----
export const LIBRARY = 'library';
export const libraryList = (api) => api.rpc('library_list').catch(() => []);
/** To choose from while adding a product: tapping one fills in name and photo. */
export function libraryPicker(api, list, name, pick) {
  const box = h('div', { cls: 'library' }), plain = (t) => t.trim().replace(/\s+/g, ' ').toLowerCase();
  const draw = () => {
    const q = plain(name.value), hits = list.filter((l) => [l.name, ...l.other_names].some((n) => plain(n).includes(q)));
    box.replaceChildren(...(hits.length ? [h('small', null, tr('Choose from the library')), h('div', { cls: 'libraryrow' }, hits.slice(0, 40).map((l) => h('button', { type: 'button', cls: 'libraryitem' + (plain(l.name) === q ? ' on' : ''), onclick: () => { name.value = l.name; draw(); pick(l); } }, productArt(api, l.id, l.name, '', LIBRARY), h('span', null, l.name), l.ready && h('i', { cls: 'taught green' }, icon('check')))))]
      : list.length && q ? [h('small', null, tr('Not in the library. Save it as your own product.'))] : []));
  };
  name.addEventListener('input', draw); draw(); return box;
}
export async function libraryPhoto(api, id) { try { return await hasProductPhoto(api, LIBRARY, id) ? await api.send('GET', `/storage/v1/object/authenticated/reference-images/${LIBRARY}/products/${id}.jpg`, { blob: true }) : null; } catch { return null; } }

export async function libraryPage(api) {
  const list = await api.rpc('library_list'), again = () => go('library');
  const edit = async (l) => {
    const n = h('input', { value: l?.name ?? '', maxlength: 120 }), o = h('input', { value: l?.other_names.join(', ') ?? '', maxlength: 1500, placeholder: 'Kafe e vogël, Makiato' }), problem = h('div'), had = l ? await hasProductPhoto(api, LIBRARY, l.id) : false; let photo = null, gone = false;
    const show = h('div', { cls: 'preview' }), draw = () => {
      const url = photo && URL.createObjectURL(photo), some = photo || (had && !gone);
      show.replaceChildren(photo ? h('span', { cls: 'art photo' }, h('img', { src: url, alt: '', onload: () => URL.revokeObjectURL(url) })) : productArt(api, gone ? null : l?.id, l?.name ?? '', '', LIBRARY),
        h('div', { cls: 'buttons' }, photoButton(some ? tr('Change photo') : tr('Add photo'), (jpeg) => { photo = jpeg; gone = false; draw(); }, 900), some && h('button', { type: 'button', cls: 'link red', onclick: () => { photo = null; gone = true; draw(); } }, tr('Remove photo'))));
    }; draw();
    const save = (then) => action(then ? tr('Save and take pictures') : tr('Save'), async () => {
      const name = n.value.trim(); if (!name) return n.focus();
      const id = await api.rpc('library_save', { p_id: l?.id ?? null, p_name: name, p_other_names: o.value.split(',').map((x) => x.trim()).filter(Boolean) });
      try { if (photo) await saveProductPhoto(api, LIBRARY, id, photo); else if (gone && had) await removeProductPhoto(api, LIBRARY, id); } catch (e) { toast(`${tr('The product is saved, but not its photo.')} ${message(e)}`); }
      d.close(); if (then) teachDialog(api, LIBRARY, { id, name }, again); else again();
    }, { cls: then ? 'wide' : 'wide quiet', fail: (e) => problem.replaceChildren(errorBar(e.status === 409 ? tr('This name is already in the library.') : e)) });
    const d = dialog(l ? tr('Library product') : tr('New library product'), show, field(tr('Name'), n), field(tr('Other names'), o, tr('How else cafés call it, separated by commas. Their products are connected by these names.')), problem, save(true), save(false),
      l && action(tr('Remove from the library'), async () => { d.close(); confirm(tr('Remove from the library?'), tr('Nobody can choose it any more. Venues that already use it keep it.'), tr('Remove'), async () => { await api.rpc('library_remove', { p_id: l.id }); again(); }); }, { cls: 'quiet red' }));
    if (!l) n.focus();
  };
  const goods = h('div', { cls: 'goods' }), draw = (q = '') => goods.replaceChildren(...list.filter((l) => [l.name, ...l.other_names].join(' ').toLowerCase().includes(q.trim().toLowerCase())).map((l) => h('button', { cls: 'good', onclick: () => edit(l) }, taughtSign({ allowed: true, products: { [l.id]: l } }, l.id), productArt(api, l.id, l.name, '', LIBRARY), h('b', null, l.name), h('span', { cls: 'dim' }, l.measured === null || l.measured === undefined ? tr('%d pictures', l.full + l.half + l.empty) : percent(l.measured)))));
  draw();
  return [back('tenants', tr('Tenants')), head(tr('Product library'), tr('Default products for every venue. Take the pictures once, the cameras of all venues know them.'), h('button', { cls: 'button small', onclick: () => edit() }, icon('plus'), tr('Add'))), list.length > 6 && h('label', { cls: 'search' }, icon('search'), h('input', { type: 'search', placeholder: tr('Search products'), 'aria-label': tr('Search products'), oninput: (e) => draw(e.target.value) })), list.length ? goods : empty('cup', tr('The library is empty'), tr('Add the drinks nearly every café sells: espresso, macchiato, cola, water.'))];
}

/** Super Admin: which restaurants, or single venues of them, get the default products. */
export async function datasetPage(api) {
  let { ready, tenants } = await api.rpc('admin_dataset_venues'), filter = 'all', words = '', deleted = false; const chosen = new Set(), problem = h('div');     // chosen: venues
  const FILTERS = { all: [tr('All'), () => true], without: [tr('Without dataset'), (t) => t.venues.some((v) => v.have === 0)], with: [tr('With dataset'), (t) => t.venues.some((v) => v.have > 0)] };
  const open = (v) => v.missing + (deleted ? v.deleted : 0), can = (t) => t.venues.filter(open), every = () => tenants.flatMap(can).filter((v) => chosen.has(v.id));
  const list = h('div', { cls: 'rows' }), chips = h('div', { cls: 'chips' }), set = (vs, on) => { for (const v of vs) on ? chosen.add(v.id) : chosen.delete(v.id); draw(); };
  const all = h('button', { cls: 'link', onclick: () => { const vs = shown().flatMap(can); set(vs, vs.some((v) => !chosen.has(v.id))); } });
  const shown = () => tenants.filter((t) => FILTERS[filter][1](t) && [t.name, t.email, ...t.venues.map((v) => v.name)].join(' ').toLowerCase().includes(words.trim().toLowerCase()));
  const apply = action('', async () => {
    const ids = every().map((v) => v.id); problem.replaceChildren(); if (!ids.length) return;
    const r = await api.rpc('admin_import_dataset', { p_venues: ids, p_deleted: deleted }); chosen.clear();
    toast(tr('%d products imported into %d venues.', r.products, r.venues), { color: 'green' }); ({ ready, tenants } = await api.rpc('admin_dataset_venues')); draw();
  }, { cls: 'wide', fail: (e) => problem.replaceChildren(errorBar(e)) });
  const tick = (vs, name) => { const n = vs.filter((v) => chosen.has(v.id)).length, box = h('input', { type: 'checkbox', cls: 'tick', 'aria-label': name, checked: vs.length > 0 && n === vs.length, disabled: !vs.length, onchange: () => set(vs, n < vs.length) }); box.indeterminate = n > 0 && n < vs.length; return box; };
  const state = (v) => pill(tr('%@ of %@', v.have, ready), v.have === 0 ? 'orange' : v.missing ? 'blue' : 'green'), gone = (v) => v.deleted > 0 && h('small', null, tr('%d deleted by the restaurant', v.deleted));
  const line = (t) => {
    const one = t.venues.length === 1 && t.venues[0], vs = can(t), name = t.name || t.email;
    return [h('label', { cls: 'row pick' + (vs.length ? '' : ' done') }, tick(vs, name), h('span', { cls: 'grow' }, h('b', null, name), h('small', null, one ? one.name : tr('%d venues', t.venues.length)), one && gone(one)), one && state(one)),
      ...(one ? [] : t.venues.map((v) => h('label', { cls: 'row pick sub' + (open(v) ? '' : ' done') }, tick(open(v) ? [v] : [], v.name), h('span', { cls: 'grow' }, h('span', null, v.name), gone(v)), state(v))))];
  };
  const draw = () => {
    chips.replaceChildren(...Object.entries(FILTERS).map(([k, [t, f]]) => h('button', { cls: 'chip blue' + (k === filter ? ' on' : ''), 'aria-pressed': String(k === filter), onclick: () => { filter = k; draw(); } }, `${t} (${tenants.filter(f).length})`)));
    const s = shown(), vs = s.flatMap(can), n = every().length;
    all.textContent = vs.length && vs.every((v) => chosen.has(v.id)) ? tr('Select none') : tr('Select all (%d)', vs.length); all.hidden = !vs.length;
    list.replaceChildren(...(s.length ? s.flatMap(line) : [note(tr('Nothing found'))]));
    apply.replaceChildren(n ? tr('Apply to %d venues', n) : tr('Select venues')); apply.disabled = !n;
  };
  draw();
  return [back('ai', tr('AI')), head(tr('Import default dataset'), tr('%d trained products in the library', ready)), ...(ready ? [
    note(tr('Selected venues get the trained products they do not have yet. They only enter the prices.')),
    h('label', { cls: 'search' }, icon('search'), h('input', { type: 'search', placeholder: tr('Search restaurants'), 'aria-label': tr('Search restaurants'), oninput: (e) => { words = e.target.value; draw(); } })), chips, h('div', { cls: 'between' }, h('span'), all), list,
    h('div', { cls: 'rows' }, toggle(tr('Also bring back deleted products'), false, (on) => { deleted = on; draw(); }, tr('Products a restaurant deleted because it does not sell them.'))), problem, h('div', { cls: 'applybar' }, apply)]
    : [empty('cup', tr('No trained products yet'), tr('Photograph the drinks in the library, then run “Save and measure dataset” on GitHub. Drinks recognised at 93% or better can be imported.'), h('a', { cls: 'button small', href: '#/library' }, tr('Product library')))])];
}

const percent = (x) => x === null || x === undefined ? tr('Not measured yet') : `${Math.round(x * 1000) / 10}%`;
export const good = (x) => x >= 0.93;
/** The button on the page of one venue. */
export function importInto(api, venue, set, again) {
  if (!set.missing && !set.deleted) { toast(tr('This venue already has the whole default dataset. Drinks below 93% are not imported.'), { color: 'green' }); return; }
  let back = !set.missing; const d = dialog(tr('Import default dataset'), h('p', null, tr('Into %@ only. The venue then has its own copy: nobody at another venue can change or delete it.', venue.name)),
    h('div', { cls: 'rows' }, h('div', { cls: 'row' }, h('span', { cls: 'grow' }, tr('New drinks')), h('b', null, String(set.missing))), set.deleted > 0 && toggle(tr('Also bring back deleted products'), back, (on) => { back = on; }, tr('%d deleted by the restaurant', set.deleted))), note(tr('The owner enters the prices. A drink without a price is not counted.')),
    action(tr('Import'), async () => { const r = await api.rpc('admin_import_dataset', { p_venues: [venue.id], p_deleted: back }); d.close(); toast(tr('%d products imported.', r.products), { color: 'green' }); again(); }, { cls: 'wide' }));
}
/** What the cameras of one venue know, with the product images. Taking one out does not delete the product. */
export async function venueDatasetPage(api, venue, top, again) {
  const { owner, products } = await api.rpc('admin_venue_dataset', { p_location: venue.id });
  const fact = (k, x, cls = '') => h('div', { cls: 'fact' }, h('span', null, k), h('b', { cls }, x));
  const open = (p) => {
    const set = async (on) => { await api.rpc('admin_set_recognised', { p_product: p.id, p_on: on }); d.close(); again(); };
    const d = dialog(p.name, h('div', { cls: 'preview' }, productArt(api, p.id, p.name, '', owner), pill(p.default ? tr('Default dataset') : tr('Own drink'), 'blue')),
      card(fact(tr('Recognised correctly'), percent(p.measured), good(p.measured) ? 'green' : 'orange'), fact(tr('Full'), p.full), fact(tr('Half full'), p.half), fact(tr('Empty'), p.empty), fact(tr('Price'), p.priced ? tr('Entered') : tr('Missing: not counted yet'), p.priced ? '' : 'orange')),
      !p.default && action(tr('Take pictures'), async () => { d.close(); teachDialog(api, owner, p, again); }, { cls: 'wide quiet', ic: 'camera' }),
      p.recognise ? action(tr('Remove from recognition'), () => set(false), { cls: 'wide quiet red' }) : action(tr('Add to recognition again'), () => set(true), { cls: 'wide' }),
      note(p.recognise ? tr('The cameras of this venue stop looking for it. The product, its price and past sales stay.') : tr('The cameras of this venue do not look for it.')));
  };
  const tile = (p) => h('button', { cls: 'good' + (p.recognise ? '' : ' off'), onclick: () => open(p) }, p.recognise && taughtSign({ allowed: true, products: { [p.id]: { ready: p.ready && (p.measured === null || good(p.measured)) } } }, p.id), productArt(api, p.id, p.name, '', owner), h('b', null, p.name), h('span', { cls: !p.recognise ? 'dim' : good(p.measured) ? 'green' : 'orange' }, !p.recognise ? tr('Removed') : p.measured === null ? tr('%d pictures', p.full + p.half + p.empty) : percent(p.measured)));
  const on = products.filter((p) => p.recognise), off = products.filter((p) => !p.recognise);
  return [top, head(tr('Dataset'), venue.name), products.length === 0 && empty('cup', tr('No trained products yet'), tr('Import the default dataset into this venue, or add its own drinks with pictures.')),
    on.length > 0 && h('div', { cls: 'goods' }, on.map(tile)), off.length > 0 && h('h2', null, tr('Removed from recognition')), off.length > 0 && h('div', { cls: 'goods' }, off.map(tile))].filter(Boolean);
}

/** Super Admin: the drinks the venues added themselves. The cameras of that customer know them by its own pictures. */
export async function ownProductsPage(api) {
  const list = await api.rpc('admin_own_products');
  return [back('ai', tr('AI')), head(tr('Own drinks of the venues'), tr('Not in the default dataset. The cameras know them by the pictures taken for that customer.')),
    list.length ? h('div', { cls: 'rows' }, list.map((p) => h('button', { cls: 'row', onclick: () => teachDialog(api, p.owner_id, p, () => go('own')) }, h('span', { cls: 'thumbart' }, productArt(api, p.id, p.name, '', p.owner_id)), h('span', { cls: 'grow' }, h('b', null, p.name), h('small', null, p.tenant)), pill(p.ready ? tr('Trained') : tr('%d pictures', p.full + p.half + p.empty), p.ready ? 'green' : 'orange'), icon('right', 'chev')))) : empty('cup', tr('No own drinks yet'), tr('They appear here when a venue adds a drink that is not in the default dataset.'))];
}
