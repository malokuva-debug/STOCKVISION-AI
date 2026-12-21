import type { Box, Detection, Track } from './types.ts';
import { iou } from './geometry.ts';

export interface TrackerConfig {
  /** minimum IoU to match a detection to an existing track */
  iouThreshold: number;
  /** detections needed before a track is reported as confirmed (suppresses flicker) */
  confirmHits: number;
  /** a track not matched for longer than this is ended */
  maxMissMs: number;
}
export const defaultTrackerConfig: TrackerConfig = { iouThreshold: 0.3, confirmHits: 3, maxMissMs: 1500 };

interface Internal extends Track { votes: Map<string, number>; obsWeight: number }

export class Tracker {
  private nextId = 1;
  private tracks: Internal[] = [];
  private cfg: TrackerConfig;
  constructor(cfg: TrackerConfig = defaultTrackerConfig) { this.cfg = cfg; }

  update(dets: Detection[], nowMs: number): { tracks: Track[]; ended: Track[] } {
    const pairs: { t: number; d: number; v: number }[] = [];
    this.tracks.forEach((t, ti) => dets.forEach((d, di) => {
      const v = iou(t.box, d.box);
      if (v >= this.cfg.iouThreshold) pairs.push({ t: ti, d: di, v });
    }));
    // highest overlap first; ties broken by index so the result is deterministic
    pairs.sort((a, b) => b.v - a.v || a.t - b.t || a.d - b.d);
    const usedT = new Set<number>(), usedD = new Set<number>();
    for (const p of pairs) {
      if (usedT.has(p.t) || usedD.has(p.d)) continue;
      usedT.add(p.t); usedD.add(p.d);
      this.apply(this.tracks[p.t], dets[p.d], nowMs);
    }
    dets.forEach((d, di) => {
      if (usedD.has(di)) return;
      const t: Internal = {
        id: this.nextId++, box: d.box, label: null, labelConfidence: 0, state: 'tentative', hits: 0,
        firstSeenMs: nowMs, lastSeenMs: nowMs, visible: true, votes: new Map(), obsWeight: 0,
      };
      this.apply(t, d, nowMs);
      this.tracks.push(t);
    });
    const ended: Track[] = [];
    this.tracks = this.tracks.filter((t, i) => {
      const matched = usedT.has(i) || t.lastSeenMs === nowMs;
      t.visible = matched;
      if (!matched && nowMs - t.lastSeenMs > this.cfg.maxMissMs) { ended.push(strip(t)); return false; }
      return true;
    });
    return { tracks: this.tracks.map(strip), ended };
  }

  private apply(t: Internal, d: Detection, nowMs: number) {
    t.box = d.box; t.hits += 1; t.lastSeenMs = nowMs; t.visible = true;
    if (t.hits >= this.cfg.confirmHits) t.state = 'confirmed';
    // Label voting with decay: one misread frame cannot flip a stable track, and frames with no label
    // (or a different label) lower the confidence of the winning label.
    t.obsWeight = t.obsWeight * 0.9 + 1;
    for (const [k, v] of t.votes) t.votes.set(k, v * 0.9);
    if (d.label) t.votes.set(d.label, (t.votes.get(d.label) ?? 0) + d.confidence);
    let best: string | null = null, bestV = 0;
    for (const [k, v] of t.votes) { if (v > bestV) { best = k; bestV = v; } }
    t.label = best;
    t.labelConfidence = best ? Math.min(1, bestV / t.obsWeight) : 0;
  }
}

function strip(t: Internal): Track {
  const { votes: _votes, obsWeight: _w, ...rest } = t;
  return { ...rest, box: { ...t.box } as Box };
}
