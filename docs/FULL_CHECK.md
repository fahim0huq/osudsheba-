# OsudSheba full check (app, server, website)

A prompt for a coding agent (or a checklist for a person) to confirm that the whole product is
healthy before a release, after a big change, or once a month. Paste everything below the line
into the agent, or follow it by hand.

---

You are checking OsudSheba: a Flutter medicine-reminder app for older adults in Bangladesh, its
Node server, and its Next.js website. Check everything below, report the results, and fix only
what is clearly broken and safe to fix. Ask before anything else.

## Where things are

| Part | Location | Live |
|---|---|---|
| Android app (Flutter) | `E:\bdapps\osudsheba` (`lib/`, `test/`, `android/`) | APK on GitHub releases of `fahim0huq/osudsheba-web` |
| Server (Node/Express) | `E:\bdapps\osudsheba\server` | https://osudsheba.onrender.com (Render, deploys on push to `main`) |
| Website (Next.js) | `E:\bdapps\osudsheba web` | https://osudsheba.vercel.app (Vercel, deploys on push to `main`) |
| Database | Firestore `osudsheba-7b88a`, Mumbai; rules in `firestore.rules` | |

## Safety rules (never break these)

1. Never send an SMS/OTP to a real number, start a real subscription, or charge anyone. Test the
   website's subscription flow only against a local server copy with no AppsPro keys and a
   temporary data folder (see "Local end-to-end test"). The only number that may be sent to the
   live server is one already on record as subscribed (it is answered before any SMS).
2. Never commit or push unless the owner says so. Never deploy, change Render/Vercel/Firebase
   settings, or delete anything.
3. Never commit `server/.env`, `android/key.properties`, keystores, service-account JSON,
   `lib/firebase_options.dart` or `google-services.json`. Never print secrets.
4. Do not touch the owner's phone unless asked; if you do, check it is unlocked and the app is
   in front first, and delete any screenshot that shows other apps.
5. Screenshots for the website use demo data only (`tool/screens/`), never a real user's.

## 1. App

Run in `E:\bdapps\osudsheba`:

- `flutter analyze` → expect "No issues found".
- `flutter test` → expect all tests to pass (212 at the last check). This includes the layout
  tests at text scale 2.0 in Bangla.
- `flutter pub outdated --no-dev-dependencies` → list packages a major version behind. Report
  only; do not upgrade without asking (notifications, Firebase and go_router need careful
  re-testing because alarms and sign-in depend on them).
- Version: `pubspec.yaml` `version:` must match `server/app-version.json`
  (`latestVersion` / `latestBuild`) for the release that is on GitHub.
- Android manifest permissions: expect only INTERNET, CAMERA, POST_NOTIFICATIONS,
  SCHEDULE_EXACT_ALARM, USE_FULL_SCREEN_INTENT, RECEIVE_BOOT_COMPLETED, VIBRATE, WAKE_LOCK.
  Anything new needs a reason.
- Release signing: `android/key.properties` exists locally and is git-ignored; a release build
  is signed with the upload key (SHA-256 `F7:A6:73:…:3E:C6`), not the debug key. Check with
  `apksigner verify --print-certs` on the APK you would publish.
- Leftovers: no `kDebugMode` buttons, no test-only screens, no `TODO`/`FIXME`, no hard-coded
  phone numbers in `lib/`.
- Note files over ~500 lines (harder to change safely). Report only.

## 2. Server

Run in `E:\bdapps\osudsheba\server`:

- `npm test` → all suites pass (123 at the last check). The runner forces a temporary JSON
  store and blank AppsPro keys, so it never reaches the real operator.
- `npm audit --omit=dev` → expect 0 vulnerabilities. `npm audit fix` (without `--force`) is
  safe; anything needing `--force` must be asked about.
- Live (read-only):
  - `GET /health` → 200 `{"status":"healthy"}`.
  - `GET /app/version` → 200, matches `server/app-version.json`.
  - `GET /web-subscription/app-info` → 200, carriers `["Robi","Cirkle"]`, ৳2.00 daily.
  - `GET /subscription/status` with no sign-in → 401.
  - `GET /subscription/diagnostic` with no token → 404.
- Live-server safety (these must stay true; tests in `test/scale.test.js` cover them):
  - On Render the server refuses to start without Firestore credentials or a token secret.
  - On Render the 000000 test code and the `mock_token_for_` test sign-in are always refused.
  - A Firestore failure fails the request; it never falls back to the JSON file.
  - Website rate limits count per phone number / OTP reference / token, not per IP.

## 3. Website

Run in `E:\bdapps\osudsheba web`:

- `npx tsc --noEmit -p .` → no errors.
- `npx eslint .` → no errors.
- `npx next build` → "Compiled successfully".
- `npm audit --omit=dev` → expect 0 vulnerabilities (Next.js has had critical issues; keep it
  on the newest patch release of its major version).
- The production build must not contain the test-code box: no "Use 000000" in `.next/static`.
- Every page renders an `<h1>`: `/`, `/features`, `/subscribe`, `/download`, `/faq`,
  `/privacy`, `/terms`.
- Every image has `alt` text (decorative images use `alt=""`).
- Wording: the operators are "Robi" and "Cirkle" (never "Airtel"); price "৳2 a day plus VAT, SD
  and SC"; no claims the app does not make (no "AI", no "emergency service").
- Open the site in a browser at desktop width and at 375 px: no horizontal scrolling, no console
  errors from the site, the screen showcase switches screens and বাংলা/English.

## 4. Live and cross-system

- Website pages on https://osudsheba.vercel.app all return 200, including `/screens/home_bn.png`,
  `/robots.txt`, `/sitemap.xml`.
- Download gate: `GET /api/subscription/download` without a pass → redirect to
  `/subscribe?error=subscription_required`.
- Latest GitHub release (`/repos/fahim0huq/osudsheba-web/releases/latest`) has exactly one
  `.apk`, named after its version (e.g. `OsudSheba-1.0.2.apk`); the website serves whichever
  `.apk` the newest release holds. Download it and check with `aapt2 dump badging` that
  versionName/versionCode match `server/app-version.json`, and that its size matches the
  signed APK in `build/release_upload/`.
- With a download pass, `/api/subscription/download` redirects to that release asset.
- Firestore rules end with a deny-all catch (`match /{document=**}` → `if false`).
- Secrets scan of both repos (tracked files only): no `.env`, keystores, service-account JSON,
  `firebase_options.dart`, `google-services.json`, private keys, Google API keys or live tokens.

## Local end-to-end test (website subscription, no real SMS)

1. Seed a temporary folder with `subscriptions.json` containing one invented, active number
   (for example `01800000001`) and an empty `webhook_events.json`.
2. Start the server: `PORT=3999`, `NODE_ENV=test`, `SUBSCRIPTION_DATA_DIR=<temp folder>`,
   `GOOGLE_APPLICATION_CREDENTIALS=`, `APPSPRO_SECRET_KEY=`, `APPSPRO_PUBLISHABLE_KEY=`,
   `APPSPRO_BASE_URL=http://127.0.0.1:9`, `DOWNLOAD_TOKEN_SECRET=local_test`.
3. Start the website with `BACKEND_INTERNAL_URL=http://localhost:3999`.
4. Expect:
   - `/download` with no pass shows "The app is for subscribers" and no download button;
   - entering `01800000001` shows "You are already subscribed" and a download button, with no
     OTP;
   - `/download` then shows "Your download is ready";
   - the download link with the pass redirects to the GitHub APK; with a forged `?token=abc.def`
     it redirects to `/subscribe`.
5. Stop both servers and delete the temporary folder.

## Report

Give one table per part (App, Server, Website, Live) with ✅ / ⚠️ / ❌ per check, then:
what you fixed (with the commit-ready diff, not committed), what needs the owner (settings,
accounts, decisions), and what is only worth knowing. Say plainly what you could not check.
