// The link in invitation and password emails. It only forwards the phone to the app; the app uses the token (account-link).
// So mail scanners and chat previews that open links by themselves do not use the invitation up.
Deno.serve((req) => {
  const q = new URL(req.url).searchParams, token = q.get('t') ?? '', kind = q.get('k') ?? '', language = q.get('l') ?? 'en';
  const plain = (text: string, status = 200) => new Response(text, { status, headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });
  if (!/^[A-Za-z0-9_-]{20,200}$/.test(token) || !['invite', 'recovery'].includes(kind) || !/^[a-z]{2}$/.test(language)) return plain('This link is not complete. Please open it again from the email.', 400);
  if (!/iPhone|iPad|iPod/.test(req.headers.get('user-agent') ?? '')) return plain('Please open this link on the iPhone that has the app installed.');
  return new Response(null, { status: 302, headers: { location: `stockvision://account?t=${token}&k=${kind}&l=${language}`, 'cache-control': 'no-store', 'referrer-policy': 'no-referrer' } });
});
