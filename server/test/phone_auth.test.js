/**
 * Phone sign-in = subscription. Fake AppsPro, store and Firebase Auth: nothing real is called.
 */
const http = require('http');
const express = require('express');
const { createPhoneAuthRouter } = require('../routes/phone-auth.routes');
const { SubscriptionService } = require('../services/subscription.service');

let passed = 0, failed = 0;
const check = (ok, msg) => { if (ok) { passed++; console.log(`[PASS] ${msg}`); } else { failed++; console.error(`[FAIL] ${msg}`); } };

function fakes({ subscribed = {}, liveActive = {}, users = {}, otpResult } = {}) {
  const calls = { otpRequests: [], created: [], saved: {} };
  let clock = Date.now();
  return {
    calls,
    advance: (ms) => { clock += ms; },
    deps: {
      now: () => clock,
      subs: {
        normalizeStatus: SubscriptionService.normalizeStatus,
        findSubscriptionByPhone: async (p) => (subscribed[p] ? { phone: p, entitlementActive: true } : null),
        saveSubscription: async (uid, data) => { calls.saved[uid] = data; return data; },
      },
      appspro: {
        getLiveStatusByPhone: async (p) => ({ subscription_status: liveActive[p] ? 'REGISTERED' : 'UNREGISTERED' }),
        requestOtp: async (phone, uid) => { calls.otpRequests.push({ phone, uid }); return otpResult || { reference_no: `ref_${calls.otpRequests.length}` }; },
        verifyOtp: async (ref, otp) => {
          if (otp === '123456') return { subscription_status: 'REGISTERED', subscriber_id: 'tel:88018' };
          if (otp === '222222') return { subscription_status: 'PENDING CHARGE' };
          const e = new Error('Invalid OTP'); e.status = 400; throw e;
        },
      },
      auth: () => ({
        getUserByPhoneNumber: async (n) => { if (users[n]) return { uid: users[n] }; const e = new Error('nf'); e.code = 'auth/user-not-found'; throw e; },
        createUser: async ({ phoneNumber }) => { const uid = `new_${phoneNumber.slice(-4)}`; calls.created.push(phoneNumber); users[phoneNumber] = uid; return { uid }; },
        createCustomToken: async (uid) => `token_for_${uid}`,
      }),
    },
  };
}

async function serve(f, options) {
  const app = express();
  app.use(express.json());
  app.use('/auth/phone', createPhoneAuthRouter(f.deps, options));
  const server = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  const post = (path, body) => new Promise((resolve, reject) => {
    const req = http.request({ hostname: '127.0.0.1', port: server.address().port, path, method: 'POST', headers: { 'Content-Type': 'application/json' } }, (res) => {
      let d = ''; res.on('data', (c) => (d += c)); res.on('end', () => resolve({ status: res.statusCode, body: JSON.parse(d) }));
    });
    req.on('error', reject); req.end(JSON.stringify(body));
  });
  return { post, close: () => server.close() };
}

async function run() {
  console.log('\n=== PHONE SIGN-IN = SUBSCRIPTION ===\n');

  let f = fakes(); let s = await serve(f);
  check((await s.post('/auth/phone/start', { phone: '01712345678' })).body.error === 'UNSUPPORTED_NUMBER', 'other operators are refused');

  let r = await s.post('/auth/phone/start', { phone: '01811112222' });
  check(r.body.mode === 'operator' && r.body.referenceNo === 'ref_1', 'new number: operator code sent');
  check(f.calls.created[0] === '+8801811112222' && f.calls.otpRequests[0].uid === 'new_2222', '...a Firebase account is made for the number and tied to the code');

  check((await s.post('/auth/phone/verify', { referenceNo: 'ref_1', otp: '999999' })).body.error === 'WRONG_CODE', 'wrong code refused');
  r = await s.post('/auth/phone/verify', { referenceNo: 'ref_1', otp: '123456' });
  check(r.body.token === 'token_for_new_2222' && r.body.entitlementActive === true, 'right code: signed in and subscribed in one step');
  check(f.calls.saved.new_2222?.phone === '01811112222', '...the plan is saved on that account with the number');
  check((await s.post('/auth/phone/verify', { referenceNo: 'ref_1', otp: '123456' })).body.error === 'CODE_EXPIRED', 'a used code cannot be used again');
  s.close();

  f = fakes({ users: { '+8801833334444': 'old_uid' } }); s = await serve(f);
  r = await s.post('/auth/phone/start', { phone: '+880 1833-334444' });
  check(f.calls.created.length === 0 && f.calls.otpRequests[0].uid === 'old_uid', 'existing account for the number is reused');
  r = await s.post('/auth/phone/verify', { referenceNo: r.body.referenceNo, otp: '222222' });
  check(r.body.token === 'token_for_old_uid' && r.body.status === 'pending', 'charge still pending: signed in, plan pending');
  s.close();

  f = fakes({ subscribed: { '01855556666': true }, liveActive: { '01877778888': true } }); s = await serve(f);
  check((await s.post('/auth/phone/start', { phone: '01855556666' })).body.mode === 'firebase', 'already subscribed here: Firebase code, no operator code');
  check((await s.post('/auth/phone/start', { phone: '01877778888' })).body.mode === 'firebase', 'subscribed at the operator only (SMS/USSD): Firebase code');
  check(f.calls.otpRequests.length === 0, '...and no subscription code was sent to subscribed numbers');
  s.close();

  f = fakes({ otpResult: { status_detail: 'user already registered' } }); s = await serve(f);
  check((await s.post('/auth/phone/start', { phone: '01899990000' })).body.mode === 'firebase', 'AppsPro says already registered: Firebase code');
  s.close();

  f = fakes(); s = await serve(f);
  r = await s.post('/auth/phone/start', { phone: '01811110000' });
  for (let i = 0; i < 5; i++) await s.post('/auth/phone/verify', { referenceNo: r.body.referenceNo, otp: '000001' });
  check((await s.post('/auth/phone/verify', { referenceNo: r.body.referenceNo, otp: '123456' })).body.error === 'TOO_MANY_TRIES', '6th try on a code is refused, even if right');
  r = await s.post('/auth/phone/start', { phone: '01811110000' });
  f.advance(11 * 60 * 1000);
  check((await s.post('/auth/phone/verify', { referenceNo: r.body.referenceNo, otp: '123456' })).body.error === 'CODE_EXPIRED', 'codes expire after 10 minutes');
  await s.post('/auth/phone/start', { phone: '01811110000' });
  check((await s.post('/auth/phone/start', { phone: '01811110000' })).status === 429, '4th code for the same number within an hour is refused');
  s.close();

  f = fakes(); s = await serve(f, { dailyCap: 1 });
  await s.post('/auth/phone/start', { phone: '01821110000' });
  check((await s.post('/auth/phone/start', { phone: '01821110001' })).body.error === 'DAILY_CAP', 'daily cap on codes sent');
  s.close();

  console.log(`\nTEST SUMMARY: ${passed} PASSED, ${failed} FAILED\n`);
  process.exit(failed ? 1 : 0);
}
run().catch((e) => { console.error(e); process.exit(1); });
