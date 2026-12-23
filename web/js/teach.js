// Teaching the cameras a product: a few pictures of it full, empty and half full. The recorder box compares what it sees with them.
import { ApiError, action, dialog, errorBar, forgetPicture, h, icon, loadPicture, message, note, pill, readPhoto, toast, tr } from './core.js';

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
