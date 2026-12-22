// A gateway proves itself with the id and token the Super Admin created for it. Only the token's hash is stored (gateway_auth).
// deno-lint-ignore no-explicit-any
export async function gatewayAllowed(admin: any, id: string, token: string, version?: string | null): Promise<boolean> {
  if (id.length < 3 || id.length > 120 || token.length < 32 || token.length > 200) return false;
  const { data, error } = await admin.rpc('gateway_auth', { p_id: id, p_token: token, p_version: version ?? null });
  if (error) console.error('gateway_auth failed', error.message);
  return !error && data === true;
}
