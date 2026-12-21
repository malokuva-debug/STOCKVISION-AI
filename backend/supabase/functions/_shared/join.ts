export const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
export const hex = (bytes: Uint8Array) => [...bytes].map(v => v.toString(16).padStart(2, '0')).join('');
export async function sha256(value: string): Promise<string> {
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))));
}
export function randomCode(): string {
  // 160 bits of entropy, Crockford-like unambiguous alphabet.
  const alphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  const bytes = crypto.getRandomValues(new Uint8Array(25));
  return [...bytes].map(b => alphabet[b % alphabet.length]).join('');
}
export function normalizeCode(code: string): string { return code.toUpperCase().replace(/[\s-]/g, ''); }
export function cors(req: Request) {
  return { 'access-control-allow-origin': req.headers.get('origin') ?? '*', 'access-control-allow-headers': 'authorization, apikey, content-type', 'access-control-allow-methods': 'POST, OPTIONS' };
}
