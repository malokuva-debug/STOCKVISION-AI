import type { Box, Point, Zone } from './types.ts';

export function center(b: Box): Point { return { x: (b.left + b.right) / 2, y: (b.top + b.bottom) / 2 }; }

export function iou(a: Box, b: Box): number {
  const w = Math.min(a.right, b.right) - Math.max(a.left, b.left);
  const h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
  if (w <= 0 || h <= 0) return 0;
  const inter = w * h;
  const areaA = (a.right - a.left) * (a.bottom - a.top);
  const areaB = (b.right - b.left) * (b.bottom - b.top);
  const union = areaA + areaB - inter;
  return union > 0 ? inter / union : 0;
}

/** Ray casting. Points on an edge are treated as inside on the left/top edges only, which is fine for zones. */
export function pointInPolygon(p: Point, poly: Point[]): boolean {
  if (poly.length < 3) return false;
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const a = poly[i], b = poly[j];
    if ((a.y > p.y) !== (b.y > p.y) && p.x < ((b.x - a.x) * (p.y - a.y)) / (b.y - a.y) + a.x) inside = !inside;
  }
  return inside;
}

/** First zone (array order = priority) that contains the point. */
export function zoneAt(p: Point, zones: Zone[]): Zone | null {
  for (const z of zones) if (pointInPolygon(p, z.polygon)) return z;
  return null;
}
