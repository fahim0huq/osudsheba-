/** GET /app/version: what installed apps compare their build number with. */
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const express = require('express');
const { createAppVersionRouter, readAppVersion } = require('../routes/app-version.routes');

let passed = 0;
let failed = 0;
function check(ok, msg) {
  if (ok) { passed++; console.log(`[PASS] ${msg}`); } else { failed++; console.error(`[FAIL] ${msg}`); }
}
function get(port, p) {
  return new Promise((resolve, reject) => {
    http.get({ hostname: '127.0.0.1', port, path: p }, (res) => {
      let body = '';
      res.on('data', (c) => (body += c));
      res.on('end', () => resolve({ status: res.statusCode, cache: res.headers['cache-control'], body: JSON.parse(body) }));
    }).on('error', reject);
  });
}

async function run() {
  console.log('\n=== APP VERSION TESTS ===\n');
  const real = readAppVersion();
  check(Number.isInteger(real.latestBuild) && real.latestBuild >= 1, 'the committed app-version.json is valid');
  check(real.minimumBuild <= real.latestBuild, 'minimumBuild is not above latestBuild');

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'appver-'));
  const good = path.join(dir, 'good.json');
  const bad = path.join(dir, 'bad.json');
  fs.writeFileSync(good, JSON.stringify({ latestVersion: '9.9.9', latestBuild: 99 }));
  fs.writeFileSync(bad, JSON.stringify({ latestVersion: '1.0.0', latestBuild: 'three' }));

  const app = express();
  app.use('/good', createAppVersionRouter(good));
  app.use('/bad', createAppVersionRouter(bad));
  const server = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  const port = server.address().port;
  try {
    const ok = await get(port, '/good/version');
    check(ok.status === 200 && ok.body.latestBuild === 99 && ok.body.latestVersion === '9.9.9', 'serves the version');
    check(ok.body.minimumBuild === 1 && ok.body.downloadUrl.includes('/download'), 'fills defaults');
    check(/max-age=300/.test(ok.cache || ''), 'cached for 5 minutes');
    const broken = await get(port, '/bad/version');
    check(broken.status === 500 && broken.body.success === false, 'a broken file is reported, never a wrong version');
  } finally {
    server.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
  console.log(`\nTEST SUMMARY: ${passed} PASSED, ${failed} FAILED\n`);
  process.exit(failed ? 1 : 0);
}
run().catch((e) => { console.error(e); process.exit(1); });
