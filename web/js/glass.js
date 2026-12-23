// The floating glass bar on a phone, the same as in the app (GlassTabBar.swift): hold the drop and it swells, drag it and it pulls
// itself along like something liquid and magnifies what is under it, let go and it settles on the nearest tab.
// The links below it stay links, for the keyboard and for screen readers. On a wide window this does nothing.
export const svg = (tag, props, ...kids) => { const e = document.createElementNS('http://www.w3.org/2000/svg', tag); for (const [k, v] of Object.entries(props)) e.setAttribute(k, v); e.append(...kids); return e; };

/** A capsule at rest. While it moves, the front stays big and the back is drawn out thin behind it. */
function goo(head, tail, width, height, y) {
  const way = tail > head ? -1 : 1, gap = Math.min(Math.abs(head - tail), width * 1.5), pull = Math.min(1, gap / width), big = height / 2 * (1 + 0.03 * pull), small = height / 2 * (1 - 0.42 * pull);
  const right = Math.max(big, width / 2) - big, left = -gap - (Math.max(small, width / 2) - small), bend = (right - left) / 2, k = 0.5523, p = (x, dy) => `${(head + way * x).toFixed(2)} ${(y + dy).toFixed(2)}`;
  return `M${p(left, -small)}C${p(left + bend * 1.1, -small)} ${p(right - bend * 0.7, -big)} ${p(right, -big)}C${p(right + big * k, -big)} ${p(right + big, -big * k)} ${p(right + big, 0)}C${p(right + big, big * k)} ${p(right + big * k, big)} ${p(right, big)}`
    + `C${p(right - bend * 0.7, big)} ${p(left + bend * 1.1, small)} ${p(left, small)}C${p(left - small * k, small)} ${p(left - small, small * k)} ${p(left - small, 0)}C${p(left - small, -small * k)} ${p(left - small * k, -small)} ${p(left, -small)}Z`;
}

export function glassBar(nav, tabs, go) {
  const phone = matchMedia('(max-width:860px)'), calm = matchMedia('(prefers-reduced-motion:reduce)'), row = nav.querySelector('.tabs');
  const stop = (at, o) => svg('stop', { offset: at, 'stop-color': '#fff', 'stop-opacity': o }), id = 'g' + Math.random().toString(36).slice(2, 8);
  const fill = svg('path', { fill: `url(#${id}f)` }), glow = svg('path', { fill: 'none', stroke: '#f5b82e', 'stroke-width': 7, filter: `url(#${id}b)` }), rim = svg('path', { fill: 'none', stroke: `url(#${id}r)`, 'stroke-width': 1 }), inside = svg('path', {});
  const drawing = svg('svg', {}, svg('defs', {}, svg('linearGradient', { id: id + 'f', x1: 0, y1: 0, x2: 0, y2: 1 }, stop(0, 0.21), stop(1, 0.08)), svg('linearGradient', { id: id + 'r', x1: 0, y1: 0, x2: 1, y2: 1 }, stop(0, 0.85), stop(0.5, 0.15), stop(1, 0.5)), svg('filter', { id: id + 'b', x: '-40%', y: '-40%', width: '180%', height: '180%' }, svg('feGaussianBlur', { stdDeviation: 4 })), svg('clipPath', { id: id + 'c' }, inside)), fill, svg('g', { 'clip-path': `url(#${id}c)` }, glow), rim);
  const lens = document.createElement('div'), glass = document.createElement('div'); lens.className = 'lens'; glass.className = 'glass'; glass.setAttribute('aria-hidden', 'true');
  const shown = tabs.map(([id, make]) => { const e = document.createElement('div'); e.dataset.tab = id; e.append(...make()); return e; }); lens.append(...shown); glass.append(drawing, lens); nav.append(glass);

  let index = -1, head = 0, tail = 0, press = 0, vh = 0, vt = 0, vp = 0, target = 0, held = false, frame = 0, last = 0, width = 0, pointer = null;
  const inset = 5, cell = () => (width - 2 * inset) / tabs.length, middle = (i) => inset + cell() * (i + 0.5), nearest = (x) => Math.min(tabs.length - 1, Math.max(0, Math.floor((x - inset) / cell())));
  const draw = () => {
    const c = cell(), d = goo(head, tail, c + 20 * press, 54 + 18 * press, 32); for (const e of [fill, glow, rim, inside]) e.setAttribute('d', d);
    glow.style.opacity = 0.65 * press; rim.style.opacity = 0.28 + 0.72 * press; fill.style.opacity = 1 - 0.35 * press;
    lens.style.clipPath = `path("${d}")`; row.style.clipPath = `path(evenodd,"M-40 -40H${width + 40}V104H-40Z${d}")`; nav.style.transform = press ? `scale(${1 + 0.012 * press})` : '';
    shown.forEach((e, i) => { const away = middle(i) - head, near = Math.max(0, 1 - Math.abs(away) / c); e.style.transform = press ? `translateX(${(away * 0.06 * press).toFixed(2)}px) scale(${(1 + 0.24 * press * near).toFixed(3)})` : ''; });
  };
  const step = (now) => {
    const t = Math.min(1 / 30, Math.max(0, (now - last) / 1000 || 1 / 60)) / 2; last = now;
    for (let i = 0; i < 2; i++) { vh += ((target - head) * (held ? 850 : 300) - vh * (held ? 48 : 23)) * t; head += vh * t; vt += ((head - tail) * 210 - vt * 23) * t; tail += vt * t; vp += (((held ? 1 : 0) - press) * 360 - vp * 21) * t; press += vp * t; }
    if (!held && Math.abs(head - target) < 0.2 && Math.abs(tail - target) < 0.2 && Math.abs(press) < 0.004 && Math.abs(vh) < 2 && Math.abs(vt) < 2) { head = tail = target; press = vh = vt = vp = 0; frame = 0; draw(); return; }
    draw(); frame = requestAnimationFrame(step);
  };
  const move = (x, hold) => { target = x; held = hold; if (calm.matches) head = tail = x; if (!frame) { last = 0; frame = requestAnimationFrame(step); } };
  const measure = () => { if (!phone.matches) { row.style.clipPath = nav.style.transform = ''; width = 0; return; } width = nav.clientWidth; if (!held && index >= 0) { head = tail = target = middle(index); draw(); } };

  const at = (e) => e.clientX - nav.getBoundingClientRect().left;
  const follow = (e) => { if (e.pointerId === pointer) move(Math.min(middle(tabs.length - 1) + 6, Math.max(middle(0) - 6, at(e))), true); };
  nav.addEventListener('pointerdown', (e) => { if (!phone.matches || e.button || pointer !== null) return; pointer = e.pointerId; try { nav.setPointerCapture(pointer); } catch { /* already gone */ } follow(e); });
  nav.addEventListener('pointermove', follow);
  nav.addEventListener('pointerup', (e) => { if (e.pointerId !== pointer) return; pointer = null; const i = nearest(at(e)); move(middle(i), false); go(tabs[i][0]); });
  nav.addEventListener('pointercancel', (e) => { if (e.pointerId === pointer) { pointer = null; move(middle(Math.max(0, index)), false); } });
  nav.addEventListener('click', (e) => { if (phone.matches && e.detail) e.preventDefault(); }, true);          // the pointer has done it already; a keyboard click has no detail
  nav.addEventListener('contextmenu', (e) => { if (phone.matches) e.preventDefault(); });
  const watch = new ResizeObserver(measure); watch.observe(nav); phone.addEventListener('change', measure);
  return {
    select(tab) { const i = tabs.findIndex(([t]) => t === tab), first = index < 0; if (i < 0) return; index = i; if (first || !width) measure(); else if (!held && phone.matches) move(middle(i), false); },
    stop() { watch.disconnect(); phone.removeEventListener('change', measure); cancelAnimationFrame(frame); },
  };
}
