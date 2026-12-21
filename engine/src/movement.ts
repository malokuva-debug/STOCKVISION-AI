import type { Box, MovementEvent, Track, Verification, Zone, EventType } from './types.ts';
import { center, iou, zoneAt } from './geometry.ts';

export interface MovementConfig {
  /** how long a product must stay in a zone before it counts as placed / moved / returned */
  settleMs: number;
  /** how long a product must stay outside every zone before it counts as picked up */
  exitMs: number;
  /** a product that vanishes in place may come back within this time without any event */
  occlusionGraceMs: number;
  /** minimum overlap to treat a reappearing product as the same object */
  reidIou: number;
  /** below this label confidence a settled product is reported as unknown */
  unknownConfidence: number;
  /** at or above this label confidence an event is "estimated" instead of "needs_confirmation" */
  estimatedConfidence: number;
  /** products already in view when the engine starts are the baseline, not placements */
  warmupMs: number;
}
export const defaultMovementConfig: MovementConfig = {
  settleMs: 800, exitMs: 500, occlusionGraceMs: 4000, reidIou: 0.4,
  unknownConfidence: 0.6, estimatedConfidence: 0.8, warmupMs: 2000,
};

interface State {
  settled: string | null;
  candidate: string | null;       // zone id, '' = outside every zone, null = none
  candidateSince: number;
  pickedFrom: string | null;
  announcedUnknown: boolean;
  baseline: boolean;
}
interface Loss { label: string | null; confidence: number; zoneId: string; box: Box; lostAtMs: number; trackId: number }

/**
 * Turns tracked objects into inventory movement events.
 * It never emits a sale: a disappearing product is only ever "picked up" or "removed (unverified)".
 * Sales come from matching those events to POS transactions or an employee confirmation.
 * Events produced here are never "confirmed"; only a person or a POS match can confirm.
 */
export class MovementEngine {
  private cfg: MovementConfig;
  private zones: Zone[];
  private startMs: number | null = null;
  private states = new Map<number, State>();
  private losses: Loss[] = [];
  private seq = 0;
  private idPrefix: string;

  constructor(zones: Zone[], cfg: MovementConfig = defaultMovementConfig, idPrefix = 'e') {
    this.zones = zones; this.cfg = cfg; this.idPrefix = idPrefix;
  }

  setZones(zones: Zone[]) { this.zones = zones; }

  update(tracks: Track[], ended: Track[], nowMs: number): MovementEvent[] {
    if (this.startMs === null) this.startMs = nowMs;
    const out: MovementEvent[] = [];

    for (const t of ended) {
      const st = this.states.get(t.id);
      this.states.delete(t.id);
      if (st && st.settled !== null) {
        this.losses.push({ label: t.label, confidence: t.labelConfidence, zoneId: st.settled, box: t.box, lostAtMs: t.lastSeenMs, trackId: t.id });
      }
    }

    for (const t of [...tracks].sort((a, b) => a.id - b.id)) {
      if (t.state !== 'confirmed' || !t.visible) continue;
      let st = this.states.get(t.id);
      if (!st) {
        st = { settled: null, candidate: null, candidateSince: 0, pickedFrom: null, announcedUnknown: false,
               baseline: t.firstSeenMs - this.startMs < this.cfg.warmupMs };
        const idx = this.matchLoss(t);
        if (idx >= 0) { st.settled = this.losses[idx].zoneId; st.baseline = false; this.losses.splice(idx, 1); }
        this.states.set(t.id, st);
      }
      this.step(t, st, nowMs, out);
    }

    // Products that vanished in place and never came back: report, but never as a sale.
    this.losses = this.losses.filter(l => {
      if (nowMs - l.lostAtMs <= this.cfg.occlusionGraceMs) return true;
      out.push(this.make('removed_unverified', l.trackId, l.label, l.confidence, l.zoneId, null, nowMs, 'unverified'));
      return false;
    });
    return out;
  }

  private matchLoss(t: Track): number {
    let best = -1, bestIou = this.cfg.reidIou;
    this.losses.forEach((l, i) => {
      const compatible = l.label === null || t.label === null || l.label === t.label;
      const v = iou(l.box, t.box);
      if (compatible && v >= bestIou) { best = i; bestIou = v; }
    });
    return best;
  }

  private step(t: Track, st: State, nowMs: number, out: MovementEvent[]) {
    const z = zoneAt(center(t.box), this.zones);
    const cz = z ? z.id : null;
    if (cz === st.settled) {
      st.candidate = null;
    } else {
      const key = cz ?? '';
      if (st.candidate !== key) { st.candidate = key; st.candidateSince = nowMs; }
      if (nowMs - st.candidateSince >= (cz !== null ? this.cfg.settleMs : this.cfg.exitMs)) {
        if (cz !== null) {
          if (st.settled === null) {
            if (st.baseline && st.pickedFrom === null) {
              // already on the counter when scanning started: part of the baseline, not a placement
            } else if (st.pickedFrom === null) {
              out.push(this.fromTrack('placed', t, cz, null, nowMs));
            } else if (cz === st.pickedFrom) {
              out.push(this.fromTrack('returned', t, cz, st.pickedFrom, nowMs));
            } else {
              out.push(this.fromTrack('moved', t, cz, st.pickedFrom, nowMs));
            }
            st.pickedFrom = null;
          } else {
            out.push(this.fromTrack('moved', t, cz, st.settled, nowMs));
          }
          st.settled = cz; st.baseline = false;
        } else if (st.settled !== null) {
          out.push(this.fromTrack('picked_up', t, st.settled, null, nowMs));
          st.pickedFrom = st.settled; st.settled = null;
        }
        st.candidate = null;
      }
    }
    if (st.settled !== null && !st.announcedUnknown && (t.label === null || t.labelConfidence < this.cfg.unknownConfidence)) {
      st.announcedUnknown = true;
      out.push(this.fromTrack('unknown_product', t, st.settled, null, nowMs));
    }
  }

  private fromTrack(type: EventType, t: Track, zoneId: string, from: string | null, nowMs: number): MovementEvent {
    let v: Verification = t.label !== null && t.labelConfidence >= this.cfg.estimatedConfidence ? 'estimated' : 'needs_confirmation';
    if (type === 'unknown_product') v = 'needs_confirmation';
    return this.make(type, t.id, t.label, t.labelConfidence, zoneId, from, nowMs, v);
  }

  private make(type: EventType, trackId: number, label: string | null, confidence: number, zoneId: string | null,
               from: string | null, nowMs: number, v: Verification): MovementEvent {
    this.seq += 1;
    return { id: `${this.idPrefix}${this.seq}`, type, trackId, label, confidence, zoneId, fromZoneId: from, timestampMs: nowMs, verification: v };
  }
}
