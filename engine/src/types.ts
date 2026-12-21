/** Normalised image coordinates: 0..1, origin top-left. */
export interface Box { left: number; top: number; right: number; bottom: number }
export interface Point { x: number; y: number }

export interface Detection { box: Box; label: string | null; confidence: number }

export interface Track {
  id: number;
  box: Box;
  label: string | null;
  labelConfidence: number;
  state: 'tentative' | 'confirmed';
  hits: number;
  firstSeenMs: number;
  lastSeenMs: number;
  /** true when matched to a detection in the most recent update */
  visible: boolean;
}

export type ZoneKind = 'counter' | 'cashier' | 'fridge' | 'shelf' | 'preparation' | 'pickup' | 'restricted';
export interface Zone { id: string; name: string; kind: ZoneKind; polygon: Point[]; monitored: boolean }

export type EventType = 'placed' | 'picked_up' | 'moved' | 'returned' | 'removed_unverified' | 'unknown_product';
export type Verification = 'unverified' | 'needs_confirmation' | 'estimated' | 'confirmed';

export interface MovementEvent {
  id: string;
  type: EventType;
  trackId: number;
  label: string | null;
  confidence: number;
  zoneId: string | null;
  fromZoneId: string | null;
  timestampMs: number;
  verification: Verification;
}

export interface PosTransaction { id: string; occurredMs: number; lines: { label: string; quantity: number }[] }
