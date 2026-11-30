/**
 * Phone sign-in = subscription, in one step (POST /auth/phone/start, /auth/phone/verify).
 *
 * 1. start: the number is checked.
 *    - Already subscribed (website, SMS, USSD, app): { mode: 'firebase' }. AppsPro sends no
 *      code to a subscribed number and we cannot send SMS ourselves, so the app proves the
 *      number with a Firebase SMS code; the subscription is then found by that number.
 *    - Not subscribed: the Firebase account for the number is found or created, AppsPro texts
 *      its subscription code, and { mode: 'operator', referenceNo } is returned.
 * 2. verify (operator mode): the code is checked by AppsPro. Right code = the person owns the
 *    number AND the subscription starts (active, or pending while the operator charges). The
 *    plan is saved on that account and a Firebase sign-in token is returned: the app is signed
 *    in and subscribed at once, with no subscription page.
 *
 * Abuse limits: 3 codes per number per hour, 10 per IP per hour, 5 tries per code, codes
 * expire after 10 minutes, and a daily cap on all codes sent (OTP_DAILY_CAP, default 2000).
 */
const express = require('express');
const rateLimit = require('express-rate-limit');

const PENDING_TTL_MS = 10 * 60 * 1000;
const MAX_TRIES = 5;

function normalizePhone(raw) {
  let d = String(raw || '').replace(/\D/g, '');
  if (d.startsWith('880')) d = d.slice(2);
  else if (d.length === 10 && !d.startsWith('0')) d = `0${d}`;
  return d.length === 11 && (d.startsWith('018') || d.startsWith('016')) ? d : null;
}
const international = (phone) => `+88${phone}`;

function looksAlreadyRegistered(result) {
  const text = `${result?.status_detail || ''} ${result?.statusDetail || ''} ${result?.message || ''}`.toLowerCase();
  return Boolean(result?.alreadyRegistered) || text.includes('already registered') || result?.status_code === 'E1351';
}

/** Daily cap on codes sent through this route (resets at midnight UTC and on restart). */
function dailyCap(limit) {
  let day = '';
  let count = 0;
  return {
    take() {
      const today = new Date().toISOString().slice(0, 10);
      if (today !== day) { day = today; count = 0; }
      if (count >= limit) return false;
      count++;
      return true;
    },
  };
}

function defaultDeps() {
  const { AppsProService } = require('../services/appspro.service');
  const { SubscriptionService } = require('../services/subscription.service');
  const { getAuth } = require('firebase-admin/auth');
  return { appspro: AppsProService, subs: SubscriptionService, auth: () => getAuth(), now: () => Date.now() };
}

function createPhoneAuthRouter(deps = defaultDeps(), options = {}) {
  const router = express.Router();
  const pending = new Map(); // referenceNo -> { phone, uid, expires, tries }
  const cap = dailyCap(Number(options.dailyCap || process.env.OTP_DAILY_CAP) || 2000);
  const limiter = (windowMs, max, key, error) => rateLimit({
    windowMs, max, keyGenerator: key, validate: false, standardHeaders: true, legacyHeaders: false,
    message: { success: false, error, message: 'Too many tries. Please wait and try again later.' },
  });
  const byPhone = limiter(60 * 60 * 1000, 3, (req) => `p:${normalizePhone(req.body?.phone) || req.ip}`, 'TOO_MANY_CODES');
  const startByIp = limiter(60 * 60 * 1000, 10, (req) => `i:${req.ip}`, 'TOO_MANY_CODES');
  const verifyByIp = limiter(60 * 60 * 1000, 30, (req) => `v:${req.ip}`, 'TOO_MANY_TRIES');

  async function isSubscribed(phone) {
    const record = await deps.subs.findSubscriptionByPhone(phone);
    if (record && record.entitlementActive) return true;
    try {
      const live = await deps.appspro.getLiveStatusByPhone(phone);
      const status = live?.subscription_status || live?.raw?.subscriptionStatus;
      return Boolean(status) && deps.subs.normalizeStatus(status).entitlementActive;
    } catch {
      return false; // AppsPro unreachable: treat as not subscribed; AppsPro itself refuses a double subscription
    }
  }

  async function uidForPhone(phone) {
    const auth = deps.auth();
    try {
      return (await auth.getUserByPhoneNumber(international(phone))).uid;
    } catch (err) {
      if (err?.code !== 'auth/user-not-found') throw err;
      return (await auth.createUser({ phoneNumber: international(phone) })).uid;
    }
  }

  router.post('/start', startByIp, byPhone, async (req, res) => {
    const phone = normalizePhone(req.body?.phone);
    if (!phone) {
      return res.status(400).json({ success: false, error: 'UNSUPPORTED_NUMBER', message: 'Enter a Robi (018) or Cirkle (016) number.' });
    }
    try {
      if (await isSubscribed(phone)) return res.json({ success: true, mode: 'firebase' });
      if (!cap.take()) {
        console.error('[PhoneAuth] Daily code cap reached.');
        return res.status(429).json({ success: false, error: 'DAILY_CAP', message: 'Too many sign-ups today. Please try again tomorrow.' });
      }
      const uid = await uidForPhone(phone);
      const result = await deps.appspro.requestOtp(phone, uid);
      if (looksAlreadyRegistered(result)) return res.json({ success: true, mode: 'firebase' });
      const referenceNo = result?.reference_no || result?.referenceNo || result?.data?.reference_no;
      if (!referenceNo) throw new Error('No reference from AppsPro');
      pending.set(referenceNo, { phone, uid, expires: deps.now() + PENDING_TTL_MS, tries: 0 });
      return res.json({ success: true, mode: 'operator', referenceNo });
    } catch (err) {
      console.error('[PhoneAuth] start failed:', err.message);
      return res.status(502).json({ success: false, error: 'CODE_NOT_SENT', message: 'Could not send the code. Please try again.' });
    }
  });

  router.post('/verify', verifyByIp, async (req, res) => {
    const referenceNo = String(req.body?.referenceNo || '');
    const otp = String(req.body?.otp || '').replace(/\D/g, '');
    const entry = pending.get(referenceNo);
    if (!entry || entry.expires < deps.now()) {
      pending.delete(referenceNo);
      return res.status(400).json({ success: false, error: 'CODE_EXPIRED', message: 'This code has expired. Please ask for a new one.' });
    }
    if (++entry.tries > MAX_TRIES) {
      pending.delete(referenceNo);
      return res.status(429).json({ success: false, error: 'TOO_MANY_TRIES', message: 'Too many wrong codes. Please ask for a new one.' });
    }
    let result;
    try {
      result = await deps.appspro.verifyOtp(referenceNo, otp, entry.uid);
    } catch (err) {
      return res.status(400).json({ success: false, error: 'WRONG_CODE', message: 'That code is not right. Please check and try again.' });
    }
    const rawStatus = result?.subscription_status || result?.status || 'unknown';
    const { status, entitlementActive } = deps.subs.normalizeStatus(rawStatus);
    if (!entitlementActive && status !== 'pending') {
      return res.status(400).json({ success: false, error: 'NOT_SUBSCRIBED', message: 'The subscription could not be started. Please check with your operator.' });
    }
    try {
      await deps.subs.saveSubscription(entry.uid, {
        status: rawStatus,
        phone: entry.phone,
        appsproSubscriberId: result?.subscriber_id || result?.subscriberId || null,
        frequency: result?.frequency || 'daily',
      });
      const token = await deps.auth().createCustomToken(entry.uid);
      pending.delete(referenceNo);
      console.log(`[PhoneAuth] Signed in and ${status} for uid ${entry.uid}.`);
      return res.json({ success: true, token, status, entitlementActive });
    } catch (err) {
      console.error('[PhoneAuth] verify failed:', err.message);
      return res.status(500).json({ success: false, error: 'SIGN_IN_FAILED', message: 'Could not sign you in. Please try again.' });
    }
  });

  return router;
}

module.exports = { createPhoneAuthRouter, normalizePhone };
