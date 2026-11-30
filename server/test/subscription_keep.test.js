/**
 * A BDApps subscription lasts until the person unsubscribes: a failed daily charge or a status
 * we do not know never switches a plan off; an unsubscribe does. Plans an older, stricter rule
 * switched off come back when the operator still reports the number as subscribed.
 */
const crypto = require('crypto');
const { SubscriptionService, normalizeStatus, endsPlan } = require('../services/subscription.service');
const { AppsProService } = require('../services/appspro.service');
const { SubscriptionController } = require('../controllers/subscription.controller');
const { handleAppsProWebhook } = require('../webhooks/appspro.webhook');

let passed = 0, failed = 0;
const check = (ok, msg) => { if (ok) { passed++; console.log(`[PASS] ${msg}`); } else { failed++; console.error(`[FAIL] ${msg}`); } };

// In-memory store, normalising like the real one.
const subs = {}; const events = {};
SubscriptionService.getSubscription = async (uid) => {
  const r = subs[uid];
  if (!r) return null;
  return { ...r, ...normalizeStatus(r.status) };
};
SubscriptionService.findSubscriptionBySubscriberId = async () => null;
SubscriptionService.findSubscriptionByPhone = async () => null;
SubscriptionService.saveSubscription = async (uid, data) => {
  const merged = { ...(subs[uid] || {}), ...data, uid, lastVerifiedAt: new Date().toISOString() };
  Object.assign(merged, normalizeStatus(merged.status));
  return (subs[uid] = merged);
};
SubscriptionService.hasWebhookEventBeenProcessed = async (id) => events[id]?.processingStatus === 'processed';
SubscriptionService.recordWebhookEvent = async (id, d) => { events[id] = { ...(events[id] || {}), ...d }; };

const SECRET = process.env.APPSPRO_WEBHOOK_SECRET || 'local_test_webhook_secret';
process.env.APPSPRO_WEBHOOK_SECRET = SECRET;

function webhook(id, type, data) {
  const raw = Buffer.from(JSON.stringify({ event_id: id, event_type: type, data }));
  const ts = String(Math.floor(Date.now() / 1000));
  const req = {
    body: raw,
    headers: {
      'x-timestamp': ts,
      'x-body-sha256': crypto.createHash('sha256').update(raw).digest('hex'),
      'x-signature': crypto.createHmac('sha256', SECRET).update(Buffer.concat([Buffer.from(`${ts}.`), raw])).digest('hex'),
      'x-event-type': type,
      'x-event-id': id,
    },
  };
  return new Promise((resolve) => {
    const res = { code: 200, status(c) { this.code = c; return this; }, json(b) { resolve({ code: this.code, body: b }); } };
    handleAppsProWebhook(req, res);
  });
}

function status(uid) {
  return new Promise((resolve) => {
    const res = { code: 200, status(c) { this.code = c; return this; }, json(b) { resolve(b); } };
    SubscriptionController.getStatus({ user: { uid }, headers: {} }, res);
  });
}

async function run() {
  console.log('\n=== ONLY AN UNSUBSCRIBE ENDS A PLAN ===\n');

  for (const s of ['REGISTERED', 'TEMPORARY BLOCKED', 'temporary_blocked', 'Temporary-Blocked', 'BLOCKED']) {
    check(normalizeStatus(s).entitlementActive === true, `"${s}" keeps the plan on`);
  }
  for (const s of ['UNREGISTERED', 'cancelled', 'DEACTIVATED']) {
    check(endsPlan(s) === true && normalizeStatus(s).entitlementActive === false, `"${s}" ends the plan`);
  }
  check(!endsPlan('something_new') && !normalizeStatus('something_new').entitlementActive,
    'an unknown status neither ends a plan nor grants one');
  check(normalizeStatus('INITIAL CHARGING PENDING').status === 'pending', 'first charge still pending stays pending (not unlocked)');

  // Webhooks on an active plan.
  subs.u1 = { status: 'active', phone: '01811111111' };
  await webhook('e1', 'subscriber.temporary_blocked', { external_user_id: 'u1', status: 'TEMPORARY BLOCKED' });
  check(subs.u1.entitlementActive === true, 'failed daily charge (TEMPORARY BLOCKED event): plan stays on');
  await webhook('e2', 'subscriber.something_new', { external_user_id: 'u1' });
  check(subs.u1.entitlementActive === true && subs.u1.status === 'active', 'unknown subscriber event: plan stays on');
  await webhook('e3', 'subscriber.cancelled', { external_user_id: 'u1' });
  check(subs.u1.entitlementActive === false && subs.u1.status === 'cancelled', 'unsubscribe (subscriber.cancelled): plan off');

  // A plan an older rule switched off: the 6-hourly check restores it if still subscribed.
  const live = { u2: 'REGISTERED', u3: 'UNREGISTERED', u4: 'SOMETHING ODD' };
  AppsProService.getLiveStatusByPhone = async (phone) => ({ subscription_status: live[phone] });
  subs.u2 = { status: 'suspended_old', phone: 'u2' };
  const r2 = await status('u2');
  check(r2.valid === true && subs.u2.status === 'active', 'plan switched off by the old rule, still REGISTERED at BDApps: restored');

  subs.u3 = { status: 'active', phone: 'u3' };
  const r3 = await status('u3');
  check(r3.valid === false && subs.u3.status === 'cancelled', 'active plan, UNREGISTERED at BDApps (unsubscribed by SMS/USSD): off');

  subs.u4 = { status: 'active', phone: 'u4' };
  const r4 = await status('u4');
  check(r4.valid === true, 'active plan, odd status at BDApps: kept');

  subs.u5 = { status: 'cancelled', phone: 'u5', lastVerifiedAt: new Date().toISOString() };
  let asked = false;
  AppsProService.getLiveStatusByPhone = async () => { asked = true; return { subscription_status: 'REGISTERED' }; };
  await status('u5');
  check(!asked, 'an unsubscribed plan is not re-checked on every open');

  console.log(`\n${passed} passed, ${failed} failed`);
  if (failed) process.exit(1);
}

run().catch((e) => { console.error(e); process.exit(1); });
