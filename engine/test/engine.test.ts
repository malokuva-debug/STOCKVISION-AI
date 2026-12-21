import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Tracker } from '../src/tracker.ts';
import { MovementEngine } from '../src/movement.ts';
import { iou, pointInPolygon, zoneAt } from '../src/geometry.ts';
import { matchSales, removalsNeedingAlert, restrictedZoneAlerts } from '../src/policy.ts';
import type { MovementEvent, Zone } from '../src/types.ts';

const fixtures = JSON.parse(readFileSync(new URL('./scenarios.json', import.meta.url), 'utf8'));

function run(frames: any[], zones: Zone[]): MovementEvent[] {
  const tracker = new Tracker(), engine = new MovementEngine(zones);
  const events: MovementEvent[] = [];
  for (const f of frames) {
    const { tracks, ended } = tracker.update(f.dets, f.t);
    events.push(...engine.update(tracks, ended, f.t));
  }
  return events;
}

for (const sc of fixtures.scenarios) {
  test(`scenario: ${sc.name}`, () => {
    const got = run(sc.frames, fixtures.zones).map(e => ({
      type: e.type, label: e.label, zoneId: e.zoneId, fromZoneId: e.fromZoneId, verification: e.verification }));
    assert.deepEqual(got, sc.expect);
  });
}

test('geometry: iou and polygon', () => {
  const a = { left: 0, top: 0, right: 1, bottom: 1 }, b = { left: 0.5, top: 0, right: 1.5, bottom: 1 };
  assert.ok(Math.abs(iou(a, b) - 1 / 3) < 1e-9);
  assert.equal(iou(a, { left: 2, top: 2, right: 3, bottom: 3 }), 0);
  const sq = [{ x: 0, y: 0 }, { x: 1, y: 0 }, { x: 1, y: 1 }, { x: 0, y: 1 }];
  assert.ok(pointInPolygon({ x: 0.5, y: 0.5 }, sq));
  assert.ok(!pointInPolygon({ x: 1.5, y: 0.5 }, sq));
  assert.equal(zoneAt({ x: 0.5, y: 0.65 }, fixtures.zones)?.id, 'counter');
  assert.equal(zoneAt({ x: 0.5, y: 0.35 }, fixtures.zones), null);
});

test('tracker keeps ids stable and ends lost tracks', () => {
  const t = new Tracker();
  const d = (x: number) => [{ box: { left: x, top: 0.4, right: x + 0.1, bottom: 0.6 }, label: 'a', confidence: 0.9 }];
  let r = t.update(d(0.30), 0); const id = r.tracks[0].id;
  r = t.update(d(0.31), 200); assert.equal(r.tracks[0].id, id);
  r = t.update(d(0.32), 400); assert.equal(r.tracks[0].state, 'confirmed');
  r = t.update([], 600); assert.equal(r.tracks.length, 1); assert.equal(r.tracks[0].visible, false);
  r = t.update([], 2200); assert.equal(r.tracks.length, 0); assert.equal(r.ended.length, 1);
});

test('two objects are tracked separately', () => {
  const t = new Tracker();
  const dets = [
    { box: { left: 0.2, top: 0.4, right: 0.3, bottom: 0.6 }, label: 'a', confidence: 0.9 },
    { box: { left: 0.6, top: 0.4, right: 0.7, bottom: 0.6 }, label: 'b', confidence: 0.9 }];
  let r = t.update(dets, 0); r = t.update(dets, 200); r = t.update(dets, 400);
  assert.equal(r.tracks.length, 2);
  assert.notEqual(r.tracks[0].id, r.tracks[1].id);
});

const ev = (o: Partial<MovementEvent>): MovementEvent => ({
  id: 'x', type: 'picked_up', trackId: 1, label: 'cola', confidence: 0.9, zoneId: 'counter', fromZoneId: null,
  timestampMs: 0, verification: 'estimated', ...o });

test('sale matching: one transaction line explains one removal; the rest stay unmatched', () => {
  const events = [ev({ id: 'a', timestampMs: 1000 }), ev({ id: 'b', timestampMs: 2000, trackId: 2 })];
  const r = matchSales(events, [{ id: 't1', occurredMs: 1500, lines: [{ label: 'cola', quantity: 1 }] }]);
  assert.deepEqual(r.matches, [{ eventId: 'a', txnId: 't1' }]);
  assert.deepEqual(r.unmatchedEventIds, ['b']);
});

test('sale matching: wrong product or outside the time window never matches', () => {
  const events = [ev({ id: 'a', timestampMs: 0 })];
  assert.equal(matchSales(events, [{ id: 't', occurredMs: 10, lines: [{ label: 'fanta', quantity: 1 }] }]).matches.length, 0);
  assert.equal(matchSales(events, [{ id: 't', occurredMs: 500_000, lines: [{ label: 'cola', quantity: 1 }] }]).matches.length, 0);
});

test('alerts: unexplained removal from a monitored zone alerts only after the grace period', () => {
  const zones = fixtures.zones as Zone[];
  const e = ev({ id: 'a', timestampMs: 0 });
  assert.equal(removalsNeedingAlert([e], zones, new Set(), 60_000).length, 0);
  assert.equal(removalsNeedingAlert([e], zones, new Set(), 130_000).length, 1);
  assert.equal(removalsNeedingAlert([e], zones, new Set(['a']), 130_000).length, 0, 'explained by a sale');
});

test('alerts: no alert if the product comes back, or the zone is not monitored', () => {
  const zones = fixtures.zones as Zone[];
  const gone = ev({ id: 'a', timestampMs: 0 });
  const back = ev({ id: 'b', type: 'returned', timestampMs: 50_000 });
  assert.equal(removalsNeedingAlert([gone, back], zones, new Set(), 200_000).length, 0);
  const shelf = ev({ id: 'c', zoneId: 'shelf' });
  assert.equal(removalsNeedingAlert([shelf], zones, new Set(), 200_000).length, 0);
});

test('alerts: restricted zone activity alerts immediately', () => {
  const zones: Zone[] = [...fixtures.zones, { id: 'safe', name: 'Back room', kind: 'restricted', monitored: true, polygon: [] }];
  const r = restrictedZoneAlerts([ev({ zoneId: 'safe', type: 'placed' }), ev({ zoneId: 'counter' })], zones);
  assert.equal(r.length, 1);
});
