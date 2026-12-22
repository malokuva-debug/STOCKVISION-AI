# Supabase setup (Google sign-in, venues, live sync)

1. **Database and functions** – GitHub → Actions → *Deploy to Supabase* → Run workflow (see `backend/README.md`).
2. **Google provider** – Authentication → Sign In / Providers → Google → enable, paste the Client ID and Client Secret from a Google Cloud *Web application* OAuth client whose authorized redirect URI is `https://<project-ref>.supabase.co/auth/v1/callback`.
3. **Redirect URL** – Authentication → URL Configuration → Redirect URLs → add `stockvision://login-callback`.
4. **Email sign-in** – Authentication → Sign In / Providers → Email enabled (turn "Confirm email" off for quick testing).
5. **Realtime** – created by `schema.sql` (tables added to `supabase_realtime`); check Database → Publications.
6. **GitHub secrets** – repo → Settings → Secrets and variables → Actions: `SUPABASE_URL` (Project URL) and `SUPABASE_ANON_KEY` (anon / public key). Re-run the "Build iOS" workflow.

For local Xcode builds pass them as build settings: `xcodebuild ... SUPABASE_URL=https://xxxx.supabase.co SUPABASE_ANON_KEY=...`.

Never put the `service_role` key in the app.
