/** Webhooks: the same event 3 times is applied once; an older event after a newer one is ignored. */
const crypto = require('crypto');
const { SubscriptionService } = require('../services/subscription.service');
const { handleAppsProWebhook } = require('../webhooks/appspro.webhook');

let passed = 0, failed = 0;
const check = (ok, msg) => { if (ok) { passed++; console.log(`[PASS] ${msg}`); } else { failed++; console.error(`[FAIL] ${msg}`); } };

// In-memory stand-ins for the store, counting real saves.
const subs = {}; const events = {}; let saves = 0;
SubscriptionService.getSubscription = async (uid) => subs[uid] || null;
SubscriptionService.findSubscriptionBySubscriberId = async () => null;
SubscriptionService.saveSubscription = async (uid, data) => {
  saves++;
  const merged = { ...(subs[uid] || {}), ...data, uid };
  merged.entitlementActive = SubscriptionService.normalizeStatus(merged.status).entitlementActive;
  return (subs[uid] = merged);
};
SubscriptionService.hasWebhookEventBeenProcessed = async (id) => events[id]?.processingStatus === 'processed';
SubscriptionService.recordWebhookEvent = async (id, d) => { events[id] = { ...(events[id] || {}), ...d }; };

const SECRET = process.env.APPSPRO_WEBHOOK_SECRET || 'local_test_webhook_secret';
process.env.APPSPRO_WEBHOOK_SECRET = SECRET;

function send(eventId, type, body) {
  const raw = Buffer.from(JSON.stringify(body));
  const ts = String(Math.floor(Date.now() / 1000));
  const req = {
    body: raw,
    headers: {
      'x-timestamp': ts,
      'x-body-sha256': crypto.createHash('sha256').update(raw).digest('hex'),
      'x-signature': crypto.createHmac('sha256', SECRET).update(Buffer.concat([Buffer.from(`${ts}.`), raw])).digest('hex'),
      'x-event-type': type,
      'x-event-id': eventId,
    },
  };
  return new Promise((resolve) => {
    const res = { code: 200, status(c) { this.code = c; return this; }, json(b) { resolve({ code: this.code, body: b }); } };
    handleAppsProWebhook(req, res);
  });
}

async function run() {
  console.log('\n=== WEBHOOK DUPLICATES AND ORDER ===\n');
  const t1 = '2026-11-29T10:00:00Z', t2 = '2026-11-29T11:00:00Z';
  const verified = { event_id: 'evt_v', occurred_at: t1, data: { external_user_id: 'u1', status: 'REGISTERED' } };

  const results = [];
  for (let i = 0; i < 3; i++) results.push(await send('evt_v', 'subscriber.verified', verified));
  check(results.every((r) => r.code === 200), 'same event 3 times: all answered 200');
  check(results.filter((r) => r.body.duplicate).length === 2, '...2 of them recognised as duplicates');
  check(saves === 1 && subs.u1.entitlementActive === true, '...and the plan was saved exactly once');

  // Out of order: a cancel at 11:00 arrives, then an older "verified" from 10:30 arrives late.
  await send('evt_c', 'subscriber.cancelled', { event_id: 'evt_c', occurred_at: t2, data: { external_user_id: 'u1' } });
  check(subs.u1.status === 'cancelled', 'newer cancel applied');
  const late = await send('evt_old', 'subscriber.verified', { event_id: 'evt_old', occurred_at: '2026-11-29T10:30:00Z', data: { external_user_id: 'u1', status: 'REGISTERED' } });
  check(late.code === 200 && subs.u1.status === 'cancelled' && !subs.u1.entitlementActive, 'older "verified" arriving late is ignored: still cancelled');

  // A genuinely newer re-subscribe still works.
  await send('evt_new', 'subscriber.verified', { event_id: 'evt_new', occurred_at: '2026-11-29T12:00:00Z', data: { external_user_id: 'u1', status: 'REGISTERED' } });
  check(subs.u1.entitlementActive === true, 'newer re-subscribe is applied');

  console.log(`\nTEST SUMMARY: ${passed} PASSED, ${failed} FAILED\n`);
  process.exit(failed ? 1 : 0);
}
run().catch((e) => { console.error(e); process.exit(1); });
