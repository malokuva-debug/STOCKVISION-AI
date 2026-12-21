import type { MovementEvent, PosTransaction, Zone } from './types.ts';

const REMOVAL = new Set(['picked_up', 'removed_unverified']);

/**
 * Pairs removal events with POS transactions. A transaction line can explain at most `quantity` removals.
 * Matching proves nothing by itself, so the caller still records the result as a confirmed sale only
 * when the POS line is real; unmatched removals stay unverified.
 */
export function matchSales(events: MovementEvent[], txns: PosTransaction[], windowMs = 120_000) {
  const remaining = new Map<string, Map<string, number>>();
  for (const t of txns) {
    const m = new Map<string, number>();
    for (const l of t.lines) m.set(l.label, (m.get(l.label) ?? 0) + l.quantity);
    remaining.set(t.id, m);
  }
  const matches: { eventId: string; txnId: string }[] = [];
  const unmatched: string[] = [];
  const removals = events.filter(e => REMOVAL.has(e.type) && e.label !== null).sort((a, b) => a.timestampMs - b.timestampMs || a.id.localeCompare(b.id));
  for (const e of removals) {
    let best: PosTransaction | null = null, bestGap = Infinity;
    for (const t of txns) {
      const left = remaining.get(t.id)!.get(e.label!) ?? 0;
      const gap = Math.abs(t.occurredMs - e.timestampMs);
      if (left > 0 && gap <= windowMs && (gap < bestGap || (gap === bestGap && best !== null && t.id < best.id))) { best = t; bestGap = gap; }
    }
    if (best) { const m = remaining.get(best.id)!; m.set(e.label!, m.get(e.label!)! - 1); matches.push({ eventId: e.id, txnId: best.id }); }
    else unmatched.push(e.id);
  }
  return { matches, unmatchedEventIds: unmatched };
}

/**
 * Removal events that deserve an alert: from a monitored zone, older than the grace period, not explained by a
 * sale, and not undone by the product coming back.
 */
export function removalsNeedingAlert(events: MovementEvent[], zones: Zone[], matchedEventIds: Set<string>, nowMs: number, graceMs = 120_000): MovementEvent[] {
  const byId = new Map(zones.map(z => [z.id, z]));
  return events.filter(e => {
    if (!REMOVAL.has(e.type) || e.zoneId === null) return false;
    const z = byId.get(e.zoneId);
    if (!z || !z.monitored || z.kind === 'restricted') return false;
    if (nowMs - e.timestampMs < graceMs || matchedEventIds.has(e.id)) return false;
    const undone = events.some(o => o.timestampMs > e.timestampMs && (
      (o.type === 'returned' && o.trackId === e.trackId) ||
      (o.type === 'placed' && o.label === e.label && o.zoneId === e.zoneId)));
    return !undone;
  });
}

/** Anything placed in, moved into, or taken from a restricted zone alerts immediately. */
export function restrictedZoneAlerts(events: MovementEvent[], zones: Zone[]): MovementEvent[] {
  const restricted = new Set(zones.filter(z => z.kind === 'restricted').map(z => z.id));
  return events.filter(e => e.zoneId !== null && restricted.has(e.zoneId));
}
