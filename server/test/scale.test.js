/**
 * Checks for running with many users:
 *  - website rate limits count per phone number, not per IP (all website visitors reach the
 *    server from the website's own servers, so per-IP would be one limit shared by everyone);
 *  - the live server (Render / NODE_ENV=production) refuses to start with the throw-away JSON
 *    subscription store or with the built-in download-token key.
 */
const http = require('http');
const path = require('path');
const { spawnSync } = require('child_process');
const express = require('express');
const { isLiveServer, assertLiveConfig } = require('../services/production_guard');

let passed = 0;
let failed = 0;
function check(condition, message) {
  if (condition) {
    console.log(`[PASS] ${message}`);
    passed++;
  } else {
    console.error(`[FAIL] ${message}`);
    failed++;
  }
}

function post(port, urlPath, body) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      { hostname: '127.0.0.1', port, path: urlPath, method: 'POST', headers: { 'Content-Type': 'application/json' } },
      (res) => {
        res.resume();
        res.on('end', () => resolve(res.statusCode));
      },
    );
    req.on('error', reject);
    req.end(JSON.stringify(body));
  });
}

/** Loads a server module in a fresh Node process with extra environment; true if it loaded. */
function loads(modulePath, extraEnv) {
  const result = spawnSync(process.execPath, ['-e', `require(${JSON.stringify(modulePath)})`], {
    env: { ...process.env, ...extraEnv },
    encoding: 'utf8',
  });
  return result.status === 0;
}

async function run() {
  console.log('\n=== SCALE / LIVE-SERVER CHECKS ===\n');

  // Live-server detection and the guard itself.
  check(isLiveServer({ RENDER: 'true' }) === true, 'Render counts as the live server');
  check(isLiveServer({ NODE_ENV: 'production' }) === true, 'NODE_ENV=production counts as the live server');
  check(isLiveServer({ NODE_ENV: 'test' }) === false, 'tests are not the live server');
  let threw = false;
  try { assertLiveConfig('x', 'y', { RENDER: 'true' }); } catch { threw = true; }
  check(threw, 'guard refuses on the live server');
  threw = false;
  try { assertLiveConfig('x', 'y', { NODE_ENV: 'development' }); } catch { threw = true; }
  check(!threw, 'guard allows local development');

  // Without Firestore credentials: fine locally, refused on Render.
  const service = path.join(__dirname, '..', 'services', 'subscription.service.js');
  check(loads(service, {}), 'subscription store loads locally without Firestore');
  check(!loads(service, { RENDER: 'true' }), 'subscription store refuses to start on Render without Firestore');

  // Without a token-signing secret: fine locally, refused in production.
  const webRoutes = path.join(__dirname, '..', 'routes', 'web-subscription.routes.js');
  check(loads(webRoutes, { APPSPRO_SECRET_KEY: '', DOWNLOAD_TOKEN_SECRET: '' }), 'website routes load locally without a secret');
  check(
    !loads(webRoutes, { NODE_ENV: 'production', APPSPRO_SECRET_KEY: '', DOWNLOAD_TOKEN_SECRET: '', GOOGLE_APPLICATION_CREDENTIALS: '/nonexistent.json' }),
    'website routes refuse production without a token secret',
  );

  // A Firestore failure while running: the live server fails the request instead of quietly
  // switching to the JSON file (which Render wipes); local runs still fall back.
  const probe = `require(${JSON.stringify(service)}).SubscriptionService.findSubscriptionByPhone('01800000000')`
    + `.then(() => process.exit(0), () => process.exit(3))`;
  const firestoreDown = (extraEnv) => spawnSync(process.execPath, ['-e', probe], {
    env: { ...process.env, GOOGLE_APPLICATION_CREDENTIALS: path.join(__dirname, 'no-such-key.json'), APPSPRO_SECRET_KEY: 'x', ...extraEnv },
    encoding: 'utf8',
    timeout: 60000,
  }).status;
  check(firestoreDown({ RENDER: 'true' }) === 3, 'live server: a Firestore failure fails the request, no switch to the JSON file');
  check(firestoreDown({ NODE_ENV: 'development' }) === 0, 'local: a Firestore failure still falls back to the JSON file');

  // The 000000 test code can never work on Render, even if the test switch is turned on there.
  const simulation = (extraEnv) => spawnSync(process.execPath, ['-e',
    `process.stdout.write(String(require(${JSON.stringify(path.join(__dirname, '..', 'services', 'appspro.service.js'))}).sandboxSimulationAllowed()))`,
  ], { env: { ...process.env, APPSPRO_ALLOW_SIMULATION: 'true', ...extraEnv }, encoding: 'utf8' }).stdout.trim();
  check(simulation({ NODE_ENV: 'test' }) === 'true', 'test code works in local tests');
  check(simulation({ RENDER: 'true', NODE_ENV: '' }) === 'false', 'test code never works on Render');

  // The test-only sign-in can never work on Render, even if ALLOW_MOCK_AUTH is turned on there.
  const mockAuth = (extraEnv) => spawnSync(process.execPath, ['-e', `
    const { authenticateFirebaseToken } = require(${JSON.stringify(path.join(__dirname, '..', 'middleware', 'auth.middleware.js'))});
    const req = { headers: { authorization: 'Bearer mock_token_for_someone' } };
    const res = { status(c) { process.stdout.write('denied ' + c); return { json() {} }; } };
    Promise.resolve(authenticateFirebaseToken(req, res, () => process.stdout.write('signed in as ' + req.user.uid)));
  `], { env: { ...process.env, ALLOW_MOCK_AUTH: 'true', ...extraEnv }, encoding: 'utf8', timeout: 60000 }).stdout.trim();
  check(mockAuth({ NODE_ENV: 'test' }).startsWith('signed in'), 'test sign-in works in local tests');
  check(!mockAuth({ RENDER: 'true', NODE_ENV: '' }).startsWith('signed in'), 'test sign-in never works on Render');

  // Website OTP limit: per phone number, so one busy number does not block everyone else.
  const { webSubscriptionRouter } = require('../routes/web-subscription.routes');
  const app = express();
  app.use(express.json());
  app.use('/web-subscription', webSubscriptionRouter);
  const server = await new Promise((resolve) => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  const port = server.address().port;
  try {
    // 017 numbers are rejected (unsupported operator) without calling AppsPro, but each
    // request still counts towards the limit, which is all this needs.
    const busy = '01711111111';
    for (let i = 0; i < 5; i++) await post(port, '/web-subscription/otp/request', { phone: busy });
    check((await post(port, '/web-subscription/otp/request', { phone: busy })) === 429, '6th OTP request for the same number is limited');
    check((await post(port, '/web-subscription/otp/request', { phone: '01722222222' })) !== 429, 'another number from the same address is not limited');
    check((await post(port, '/web-subscription/otp/request', { phone: '+8801711111111' })) === 429, 'the same number written differently shares its limit');
  } finally {
    server.close();
  }

  console.log(`\nScale checks: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
