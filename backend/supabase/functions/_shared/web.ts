// Lets the web version call a function from the browser. There are no cookies: every request carries its own token, so any page may ask, but only with a token it already has.
const headers = { 'access-control-allow-origin': '*', 'access-control-allow-headers': 'authorization, apikey, content-type', 'access-control-allow-methods': 'POST, OPTIONS', 'access-control-max-age': '86400' };
export function serve(handler: (req: Request) => Response | Promise<Response>) {
  Deno.serve(async (req) => {
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers });
    let answer: Response;
    try { answer = await handler(req); } catch (e) { console.error('unexpected:', e instanceof Error ? e.message : 'error'); answer = new Response('{"error":"unexpected"}', { status: 500, headers: { 'content-type': 'application/json' } }); }
    const all = new Headers(answer.headers); for (const [k, v] of Object.entries(headers)) all.set(k, v);
    return new Response(answer.body, { status: answer.status, headers: all });
  });
}
