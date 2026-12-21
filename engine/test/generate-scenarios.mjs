// Generates test/scenarios.json, the shared fixtures used by BOTH the TypeScript tests and the Swift XCTest.
// Frames arrive every 200 ms (5 fps). Boxes are normalised, origin top-left.
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const zones = [
  { id: 'counter', name: 'Counter', kind: 'counter', monitored: true,
    polygon: [{ x: 0.1, y: 0.4 }, { x: 0.9, y: 0.4 }, { x: 0.9, y: 0.9 }, { x: 0.1, y: 0.9 }] },
  { id: 'shelf', name: 'Shelf', kind: 'shelf', monitored: false,
    polygon: [{ x: 0.1, y: 0.05 }, { x: 0.9, y: 0.05 }, { x: 0.9, y: 0.3 }, { x: 0.1, y: 0.3 }] },
];
const box = (cx, cy, w = 0.1, h = 0.2) => ({ left: cx - w / 2, top: cy - h / 2, right: cx + w / 2, bottom: cy + h / 2 });
const STEP = 200;
/** frames from `from` to `to` (inclusive, every 200 ms); `dets` is null for an empty frame */
function span(from, to, dets) {
  const out = [];
  for (let t = from; t <= to; t += STEP) out.push({ t, dets: dets ? dets.map(d => ({ ...d })) : [] });
  return out;
}
/** smooth movement from p0 to p1 between t0 and t1 (a hand moves continuously, so frames overlap) */
function glide(p0, p1, t0, t1, label, conf = 0.9) {
  const out = [];
  const n = Math.round((t1 - t0) / STEP);
  for (let i = 0; i <= n; i++) {
    const k = n === 0 ? 1 : i / n;
    out.push({ t: t0 + i * STEP, dets: [det(p0[0] + (p1[0] - p0[0]) * k, p0[1] + (p1[1] - p0[1]) * k, label, conf)] });
  }
  return out;
}
const det = (cx, cy, label, confidence = 0.9) => ({ box: box(cx, cy), label, confidence });
const COUNTER = [0.3, 0.65], OUT = [0.3, 0.35], SHELF = [0.3, 0.15];
const pos = ([x, y], label, conf) => [det(x, y, label, conf)];

const scenarios = [
  { name: 'baseline_product_is_not_a_placement',
    frames: [...span(0, 5000, pos(COUNTER, 'cola'))], expect: [] },
  { name: 'placed_after_warmup',
    frames: [...span(0, 2800, null), ...span(3000, 5000, pos(COUNTER, 'cola'))],
    expect: [{ type: 'placed', label: 'cola', zoneId: 'counter', fromZoneId: null, verification: 'estimated' }] },
  { name: 'pickup_then_return',
    frames: [...span(0, 3000, pos(COUNTER, 'cola')), ...glide(COUNTER, OUT, 3200, 4000, 'cola'),
             ...span(4200, 5000, pos(OUT, 'cola')), ...glide(OUT, COUNTER, 5200, 6000, 'cola'), ...span(6200, 7400, pos(COUNTER, 'cola'))],
    expect: [
      { type: 'picked_up', label: 'cola', zoneId: 'counter', fromZoneId: null, verification: 'estimated' },
      { type: 'returned', label: 'cola', zoneId: 'counter', fromZoneId: 'counter', verification: 'estimated' }] },
  { name: 'moved_between_zones',
    frames: [...span(0, 3000, pos(COUNTER, 'cola')), ...glide(COUNTER, SHELF, 3200, 5000, 'cola'), ...span(5200, 6400, pos(SHELF, 'cola'))],
    expect: [{ type: 'moved', label: 'cola', zoneId: 'shelf', fromZoneId: 'counter', verification: 'estimated' }] },
  { name: 'short_occlusion_is_not_an_event',
    frames: [...span(0, 3000, pos(COUNTER, 'cola')), ...span(3200, 6000, null), ...span(6200, 8000, pos(COUNTER, 'cola'))],
    expect: [] },
  { name: 'vanishing_in_place_is_unverified_not_a_sale',
    frames: [...span(0, 3000, pos(COUNTER, 'cola')), ...span(3200, 9000, null)],
    expect: [{ type: 'removed_unverified', label: 'cola', zoneId: 'counter', fromZoneId: null, verification: 'unverified' }] },
  { name: 'unknown_product_flagged_once',
    frames: [...span(3000, 6000, [{ box: box(...COUNTER), label: null, confidence: 0 }])].map(f => f),
    prefix: true,
    expect: [
      { type: 'placed', label: null, zoneId: 'counter', fromZoneId: null, verification: 'needs_confirmation' },
      { type: 'unknown_product', label: null, zoneId: 'counter', fromZoneId: null, verification: 'needs_confirmation' }] },
  { name: 'two_frame_flicker_is_ignored',
    frames: [...span(0, 2800, null), ...span(3000, 3200, pos(COUNTER, 'cola')), ...span(3400, 6000, null)], expect: [] },
  { name: 'single_misread_does_not_change_label',
    frames: [...span(0, 2800, null), ...span(3000, 4000, pos(COUNTER, 'cola')), ...span(4200, 4200, pos(COUNTER, 'fanta')), ...span(4400, 6000, pos(COUNTER, 'cola'))],
    // the label stays "cola", but the misread lowers confidence below 0.8, so a person must confirm it
    expect: [{ type: 'placed', label: 'cola', zoneId: 'counter', fromZoneId: null, verification: 'needs_confirmation' }] },
];
// the "unknown" scenario needs 2.8 s of empty frames first so the product is not part of the baseline
scenarios.find(s => s.name === 'unknown_product_flagged_once').frames.unshift(...span(0, 2800, null));
delete scenarios.find(s => s.name === 'unknown_product_flagged_once').prefix;

const file = fileURLToPath(new URL('./scenarios.json', import.meta.url));
writeFileSync(file, JSON.stringify({ zones, scenarios }, null, 1));
console.log('wrote', scenarios.length, 'scenarios');
