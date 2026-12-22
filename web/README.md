# STOCKVISION GO in the browser

The same three areas as the iPhone app (Super Admin, owner, employee), the same accounts and the same server rules. Plain HTML, CSS and JavaScript: no build step, no outside scripts.
Not here because it needs the phone: counting stock with the camera.

**Publish (Cloudflare Pages):** Workers & Pages > Create > Pages > import this GitHub repository. Production branch `main`, no build command, build output directory `web`. Every merge to `main` publishes by itself.
Then sign in there as Super Admin > Account > Web address > *Use this address*, so links in emails open it.

- `js/core.js` drawing, languages, sign-in, server calls · `js/owner.js` · `js/activities.js` · `js/employee.js` · `js/admin.js` (English on purpose) · `js/main.js` decides what is shown
- Texts come from the app's `Translations.swift`: run `python3 web/build_i18n.py` after a change.
- Test: `node web/tests/run.cjs [folder for pictures]` opens every page in a real browser against a stand-in server.
- Nothing is put on the page as HTML, so text typed by a customer can never run as code. Keep it that way: only `h()`.
