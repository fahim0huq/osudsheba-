/**
 * Subscription Controller
 * Handles user subscription operations, OTP flow, status queries, and cancellation.
 */

const { AppsProService, maskPhone } = require('../services/appspro.service');
const { SubscriptionService } = require('../services/subscription.service');

/**
 * Validate and normalize Bangladesh phone numbers.
 * Accepts: 01XXXXXXXXX, 8801XXXXXXXXX, +8801XXXXXXXXX
 */
function normalizeBangladeshPhone(phone) {
  if (!phone || typeof phone !== 'string') return null;
  let digits = phone.replace(/\D/g, '');

  if (digits.startsWith('880')) {
    digits = digits.substring(2); // keep 01XXXXXXXXX
  } else if (!digits.startsWith('0') && digits.length === 10) {
    digits = `0${digits}`;
  }

  // Must be 11 digits starting with 01
  if (digits.length === 11 && digits.startsWith('01')) {
    return digits;
  }
  return null;
}

/** The signed-in user's phone number as verified by Firebase phone sign-in, or null. */
function verifiedPhone(req) {
  return normalizeBangladeshPhone(req.user?.phone_number || req.user?.phoneNumber || '');
}

/**
 * A verified number with no subscription record here: ask BDApps (through AppsPro) whether
 * it is subscribed. This finds website subscriptions whose record was lost (before the
 * Firestore move) or never arrived. Asked at most once per LIVE_LOOKUP_MS per number, so
 * unsubscribed users opening the app do not call AppsPro every time. Returns the active
 * status string, or null (not active, unknown, or AppsPro unreachable).
 */
const LIVE_LOOKUP_MS = 5 * 60 * 1000;
const lastLiveLookup = new Map();
async function liveActiveStatusForPhone(phone) {
  const now = Date.now();
  if (now - (lastLiveLookup.get(phone) || 0) < LIVE_LOOKUP_MS) return null;
  lastLiveLookup.set(phone, now);
  if (lastLiveLookup.size > 50000) lastLiveLookup.clear();
  try {
    const live = await AppsProService.getLiveStatusByPhone(phone);
    const status = live?.subscription_status || live?.raw?.subscriptionStatus || null;
    if (!status) return null;
    return SubscriptionService.normalizeStatus(status).entitlementActive ? status : null;
  } catch (err) {
    console.warn(`[SubscriptionController] Live lookup for ${maskPhone(phone)} failed (${err.message}).`);
    return null;
  }
}

/** "tel:8801712345678" -> "01712345678" (BDApps ids can also be masked; then null). */
function phoneFromSubscriberId(subscriberId) {
  const m = /^tel:(?:\+?880)(1\d{9})$/.exec(String(subscriberId || ''));
  return m ? `0${m[1]}` : null;
}

/**
 * OTP references this server handed out, bound to the user who asked and the phone the OTP
 * went to. Verify uses this phone (never one sent by the app), so a subscription can only be
 * saved for, and later cancelled on, the number that received the OTP.
 */
const OTP_TTL_MS = 30 * 60 * 1000;
const pendingOtps = new Map();
function rememberOtp(referenceNo, uid, phone) {
  const now = Date.now();
  for (const [ref, v] of pendingOtps) if (v.expiresAt < now) pendingOtps.delete(ref);
  pendingOtps.set(String(referenceNo), { uid, phone, expiresAt: now + OTP_TTL_MS });
}

/** AppsPro unsubscribe succeeded only on S1000 or an UNREGISTERED status (per the AppsPro docs). */
function unsubscribeConfirmed(result) {
  if (!result || typeof result !== 'object') return false;
  const code = result.status_code || result.statusCode;
  const status = result.raw?.subscriptionStatus || result.subscription_status || result.status;
  return code === 'S1000' || String(status || '').toUpperCase() === 'UNREGISTERED' ||
    result.status === 'unsubscribed'; // local sandbox simulation
}

/**
 * A plan saved as active is re-checked with AppsPro at most every RECHECK_MS when the app
 * asks for status, so a number removed or unsubscribed outside the app (AppsPro dashboard,
 * SMS STOP, operator) loses premium even if no webhook arrived. The live BDApps status by
 * phone decides; without a phone, AppsPro's own record by subscriber id. If AppsPro cannot
 * be reached the plan is kept, so paying users are not locked out by an outage.
 */
// Every 6 hours by default (SUBSCRIPTION_RECHECK_MINUTES changes it). AppsPro's webhooks
// already report most changes; this is the backup, and with many users a short interval
// would mean an AppsPro call on almost every app launch.
const RECHECK_MS = (Number(process.env.SUBSCRIPTION_RECHECK_MINUTES) > 0
  ? Number(process.env.SUBSCRIPTION_RECHECK_MINUTES)
  : 6 * 60) * 60 * 1000;
// A pending plan (OTP done, operator still charging) is checked far more often, so premium
// unlocks within seconds of the operator's charge instead of never.
const PENDING_RECHECK_MS = 15 * 1000;
async function recheckWithAppsPro(uid, sub) {
  const last = Date.parse(sub.lastVerifiedAt || '') || 0;
  const wasPending = !sub.entitlementActive && sub.status === 'pending';
  if (Date.now() - last < (wasPending ? PENDING_RECHECK_MS : RECHECK_MS)) return sub;
  if (wasPending) return recheckPending(uid, sub);
  let status = null;
  try {
    if (sub.phone) {
      const live = await AppsProService.getLiveStatusByPhone(sub.phone);
      status = live?.subscription_status || live?.raw?.subscriptionStatus || null;
    } else if (sub.appsproSubscriberId) {
      const v = await AppsProService.getSubscriberStatus(sub.appsproSubscriberId);
      status = v?.valid === false ? 'UNREGISTERED' : (v?.subscriber?.status || v?.status || null);
    }
  } catch (err) {
    if (err.status === 404 && !sub.phone) {
      status = 'UNREGISTERED'; // AppsPro has no such subscriber any more
    } else {
      console.warn(`[SubscriptionController] Re-check for ${uid} failed (${err.message}); keeping current plan.`);
      return sub;
    }
  }
  if (!status) return sub;
  const { status: normalized, entitlementActive } = SubscriptionService.normalizeStatus(status);
  if (entitlementActive && !sub.entitlementActive) {
    // Subscribed at the operator but off here (switched off by an older, stricter rule).
    console.log(`[SubscriptionController] Re-check: ${uid} is ${status} at the operator; plan restored.`);
    return SubscriptionService.saveSubscription(uid, { status: 'active', cancelledAt: null });
  }
  if (entitlementActive || normalized === 'pending') {
    return SubscriptionService.saveSubscription(uid, {}); // unchanged: refresh lastVerifiedAt
  }
  if (SubscriptionService.endsPlan(status)) {
    console.log(`[SubscriptionController] Re-check: ${uid} is now ${status} at the operator; premium removed.`);
    return SubscriptionService.saveSubscription(uid, { status });
  }
  // Not an unsubscribe: a BDApps subscription lasts until the person unsubscribes.
  console.log(`[SubscriptionController] Re-check: ${uid} reported as "${status}" by the operator; plan kept.`);
  return SubscriptionService.saveSubscription(uid, {});
}

/**
 * OTP done, operator still charging. Two sources are asked, because either can be first to
 * know about the charge: the live BDApps status by phone, and AppsPro's own subscriber
 * record (updated by BDApps' charge notification). Either one saying active unlocks premium.
 * While pending, nothing here ever cancels the attempt: an early UNREGISTERED or an error just
 * keeps it pending, so a charged user is never sent back to a fresh OTP.
 */
async function recheckPending(uid, sub) {
  const seen = [];
  const sources = [];
  if (sub.phone) {
    sources.push(['live', async () => {
      const live = await AppsProService.getLiveStatusByPhone(sub.phone);
      return live?.subscription_status || live?.raw?.subscriptionStatus || null;
    }]);
  }
  if (sub.appsproSubscriberId) {
    sources.push(['appspro', async () => {
      const v = await AppsProService.getSubscriberStatus(sub.appsproSubscriberId);
      return v?.subscriber?.status || v?.status || null;
    }]);
  }
  for (const [name, ask] of sources) {
    let status = null;
    try {
      status = await ask();
    } catch (err) {
      seen.push(`${name}=error(${err.status || ''} ${err.message})`);
      continue;
    }
    seen.push(`${name}=${status}`);
    if (status && SubscriptionService.normalizeStatus(status).entitlementActive) {
      console.log(`[SubscriptionController] Re-check: ${uid} charge confirmed (${seen.join(', ')}); premium unlocked.`);
      return SubscriptionService.saveSubscription(uid, { status: 'active', subscribedAt: new Date().toISOString() });
    }
  }
  console.log(`[SubscriptionController] Re-check: ${uid} still pending (${seen.join(', ') || 'no source'}).`);
  return SubscriptionService.saveSubscription(uid, {}); // refresh lastVerifiedAt
}

class SubscriptionController {
  /**
   * GET /subscription/status and GET /appspro/subscription
   */
  static async getStatus(req, res) {
    try {
      const uid = req.user.uid;
      let sub = await SubscriptionService.getSubscription(uid);
      // Also re-checked: a plan that is off without an unsubscribe (an older rule switched
      // plans off when a daily charge failed); the operator's answer can restore it.
      if (sub && (sub.entitlementActive || sub.status === 'pending' || !SubscriptionService.endsPlan(sub.status))) {
        sub = await recheckWithAppsPro(uid, sub);
      }

      // If no active subscription for UID, check if user's phone has an active subscription (e.g., from website subscription portal)
      // Only the phone number Firebase verified at sign-in counts here, never one passed in
      // the request: otherwise anyone could attach (and then cancel) someone else's plan.
      if (!sub || !sub.entitlementActive) {
        const normalizedPhone = verifiedPhone(req);
        if (normalizedPhone) {
          const phoneSub = await SubscriptionService.findSubscriptionByPhone(normalizedPhone);
          if (phoneSub && phoneSub.entitlementActive) {
            console.log(`[SubscriptionController] Linked active website subscription for ${maskPhone(normalizedPhone)} to UID ${uid}`);
            sub = await SubscriptionService.saveSubscription(uid, {
              ...phoneSub,
              phone: normalizedPhone,
            });
          } else {
            // No record here: the operator may still know this number is subscribed.
            const liveStatus = await liveActiveStatusForPhone(normalizedPhone);
            if (liveStatus) {
              console.log(`[SubscriptionController] ${maskPhone(normalizedPhone)} is subscribed at the operator; linked to UID ${uid}.`);
              sub = await SubscriptionService.saveSubscription(uid, { status: liveStatus, phone: normalizedPhone });
            }
          }
        }
      }

      if (!sub) {
        return res.status(200).json({
          success: true,
          valid: false,
          status: 'not_subscribed',
          reason: 'not_subscribed', // proxy contract: { valid, status, reason? }
          subscription: {
            status: 'not_subscribed',
            entitlementActive: false,
            frequency: null,
            phoneMasked: null,
            subscribedAt: null,
            cancelledAt: null,
          }
        });
      }

      return res.status(200).json({
        success: true,
        valid: sub.entitlementActive,
        status: sub.status,
        reason: sub.entitlementActive ? null : sub.status,
        subscription: {
          status: sub.status,
          entitlementActive: sub.entitlementActive,
          frequency: sub.frequency,
          phoneMasked: sub.phoneMasked,
          subscribedAt: sub.subscribedAt,
          cancelledAt: sub.cancelledAt,
          lastVerifiedAt: sub.lastVerifiedAt,
        }
      });
    } catch (err) {
      console.error('[SubscriptionController] getStatus error:', err.message);
      return res.status(500).json({
        success: false,
        error: 'SUBSCRIPTION_FETCH_FAILED',
        message: 'Could not retrieve subscription status.',
      });
    }
  }

  /**
   * GET /subscription/app-info and GET /appspro/app-info
   */
  static async getAppInfo(req, res) {
    try {
      const appInfo = await AppsProService.getAppInfo();
      return res.status(200).json(appInfo);
    } catch (err) {
      console.error('[SubscriptionController] getAppInfo error:', err.message);
      return res.status(500).json({
        success: false,
        error: 'APP_INFO_FAILED',
        message: 'Could not retrieve application metadata.',
      });
    }
  }

  /**
   * POST /subscription/otp/request and POST /appspro/otp/request
   */
  static async requestOtp(req, res) {
    try {
      const uid = req.user.uid;
      const { phone } = req.body;

      if (!phone) {
        return res.status(400).json({
          success: false,
          error: 'PHONE_REQUIRED',
          message: 'Phone number is required.',
        });
      }

      const normalizedPhone = normalizeBangladeshPhone(phone);
      if (!normalizedPhone) {
        return res.status(400).json({
          success: false,
          error: 'INVALID_PHONE',
          message: 'Invalid Bangladesh mobile number. Please use a valid 11-digit mobile number.',
        });
      }

      // Check carrier support: BDApps carrier billing specifically works on Robi and Airtel
      const operatorPrefix = normalizedPhone.substring(0, 3);
      const isRobiOrAirtel = operatorPrefix === '018' || operatorPrefix === '016';
      if (!isRobiOrAirtel && process.env.APPSPRO_ENV !== 'sandbox') {
        return res.status(400).json({
          success: false,
          error: 'UNSUPPORTED_OPERATOR',
          message: 'Carrier billing is currently supported for Robi and Cirkle numbers. (Supported prefixes: 018, 016).',
        });
      }

      // Call AppsPro OTP request with external_user_id = uid
      const result = await AppsProService.requestOtp(normalizedPhone, uid);

      // Handle user already registered (e.g. BDApps returns statusCode E1351 / "user already registered")
      const isAlreadyRegistered = result.status_code === 'E1351' || 
        result.statusCode === 'E1351' ||
        (result.status_detail || '').toLowerCase().includes('already registered') ||
        (result.statusDetail || '').toLowerCase().includes('already registered') ||
        (result.message || '').toLowerCase().includes('already registered');

      if (isAlreadyRegistered) {
        // No OTP is sent for a number that is already subscribed, so nothing proves this user
        // owns it. Grant it only if Firebase verified this number at sign-in, or it is already
        // this user's own subscription. Otherwise anyone could type a subscribed number, get
        // premium for free, and then cancel the real owner's plan with "Unsubscribe".
        const own = await SubscriptionService.getSubscription(uid);
        const ownsNumber = verifiedPhone(req) === normalizedPhone || Boolean(own && own.phone === normalizedPhone);
        if (!ownsNumber) {
          console.warn(`[SubscriptionController] ${maskPhone(normalizedPhone)} is already subscribed but not proven to belong to ${uid}.`);
          return res.status(409).json({
            success: false,
            error: 'ALREADY_SUBSCRIBED_ELSEWHERE',
            message: 'এই নম্বরে আগে থেকেই সাবস্ক্রিপশন চালু আছে। এই নম্বর দিয়ে (ফোন নম্বরে) লগইন করলে প্রিমিয়াম পাবেন।',
            messageEn: 'This number already has a subscription. Sign in with this phone number to use it.',
          });
        }
        console.log(`[SubscriptionController] Phone ${maskPhone(normalizedPhone)} is already registered to ${uid}. Granting entitlement.`);
        const savedRecord = await SubscriptionService.saveSubscription(uid, {
          status: 'active',
          phone: normalizedPhone,
        });

        return res.status(200).json({
          success: true,
          alreadyRegistered: true,
          valid: true,
          entitlementActive: true,
          status: 'active',
          subscription: {
            status: 'active',
            entitlementActive: true,
            phoneMasked: savedRecord.phoneMasked,
            subscribedAt: savedRecord.subscribedAt,
          },
          message: 'Your phone number is already registered and active!',
        });
      }

      const refNo = result.reference_no || result.referenceNo || result.ref_id || result.data?.reference_no;
      const code = result.status_code || result.statusCode;
      // AppsPro can answer HTTP 200 with an error code (e.g. E13xx) and no reference: no OTP
      // was sent, so do not tell the user to wait for one.
      if (!refNo || (code && String(code).startsWith('E'))) {
        console.warn(`[SubscriptionController] OTP not sent for ${maskPhone(normalizedPhone)}: ${code} ${result.status_detail || ''}`);
        return res.status(502).json({
          success: false,
          error: 'OTP_NOT_SENT',
          status_code: code || null,
          message: 'ওটিপি পাঠানো যায়নি। কিছুক্ষণ পরে আবার চেষ্টা করুন।',
          messageEn: `Could not send the OTP${result.status_detail ? ` (${result.status_detail})` : ''}. Please try again later.`,
        });
      }
      rememberOtp(refNo, uid, normalizedPhone);

      return res.status(200).json({
        success: true,
        reference_no: refNo,
        referenceNo: refNo,
        status_code: result.status_code || result.statusCode || '200',
        message: 'OTP has been sent to your mobile phone.',
      });
    } catch (err) {
      console.error('[SubscriptionController] requestOtp error:', err.message);
      const statusCode = err.status || 500;
      return res.status(statusCode).json({
        success: false,
        error: err.data?.error || 'OTP_REQUEST_FAILED',
        message: err.message || 'Failed to request OTP. Please try again later.',
      });
    }
  }

  /**
   * POST /subscription/otp/verify and POST /appspro/otp/verify
   */
  static async verifyOtp(req, res) {
    try {
      const uid = req.user.uid;
      const referenceNo = req.body.referenceNo || req.body.reference_no;
      const otp = req.body.otp;

      if (!referenceNo || !otp) {
        return res.status(400).json({
          success: false,
          error: 'PARAMS_MISSING',
          message: 'Reference number and OTP code are required.',
        });
      }

      const pending = pendingOtps.get(String(referenceNo));
      if (pending && pending.uid !== uid) {
        return res.status(403).json({
          success: false,
          error: 'OTP_REFERENCE_NOT_YOURS',
          message: 'This OTP was requested from another account. Please request a new OTP.',
        });
      }

      // Call AppsPro OTP verification
      const result = await AppsProService.verifyOtp(referenceNo, String(otp).trim(), uid);

      // Inspect subscription status from AppsPro
      // In AppsPro: status may be 'REGISTERED', 'ACTIVE', 'PENDING', 'INITIAL CHARGING PENDING'
      const rawStatus = result.subscription_status || result.status || 'unknown';
      const subscriberId = result.subscriber_id || result.subscriberId || result.data?.subscriber_id || null;
      const localSubscriberId = result.local_subscriber_id || result.id || null;
      const frequency = result.frequency || result.plan?.frequency || 'daily';
      // The number the OTP went to (remembered at request time), else the one inside the
      // BDApps subscriber id. Never a number sent by the app.
      const subscriberPhone = (pending && pending.phone) || phoneFromSubscriberId(subscriberId) ||
        normalizeBangladeshPhone(result.phone || '');
      if (pending) pendingOtps.delete(String(referenceNo));

      let { status: normalizedStatus, entitlementActive } = SubscriptionService.normalizeStatus(rawStatus);
      // The charge notification (webhook) can arrive before this reply. If it already made
      // this same subscription active, do not overwrite it with the reply's older "pending".
      let savedStatus = rawStatus;
      if (normalizedStatus === 'pending') {
        const existing = await SubscriptionService.getSubscription(uid);
        if (existing && existing.entitlementActive &&
            ((subscriberId && existing.appsproSubscriberId === subscriberId) ||
             (subscriberPhone && existing.phone === subscriberPhone))) {
          console.log(`[SubscriptionController] Verify said ${rawStatus} but ${uid} is already active (webhook first).`);
          savedStatus = 'active';
          normalizedStatus = 'active';
          entitlementActive = true;
        }
      }

      // Save subscription record with authoritative status
      const savedRecord = await SubscriptionService.saveSubscription(uid, {
        status: savedStatus,
        appsproSubscriberId: subscriberId,
        appsproLocalSubscriberId: localSubscriberId,
        phone: subscriberPhone,
        frequency: frequency,
        isSandbox: process.env.APPSPRO_ENV === 'sandbox',
      });

      if (entitlementActive) {
        console.log(`[SubscriptionController] OTP verified and subscription ACTIVE for ${uid}. Entitlement GRANTED.`);

        return res.status(200).json({
          success: true,
          valid: true,
          isSubscribed: true,
          subscriber_id: subscriberId,
          subscription_status: 'active',
          status: 'active',
          entitlementActive: true,
          subscription: {
            status: 'active',
            entitlementActive: true,
            frequency: savedRecord.frequency,
            phoneMasked: savedRecord.phoneMasked,
            subscribedAt: savedRecord.subscribedAt,
          },
          message: 'Subscription confirmed successfully.',
        });
      } else if (normalizedStatus === 'pending') {
        console.warn(`[SubscriptionController] OTP verified for ${uid} but charging is PENDING (insufficient balance). Entitlement LOCKED.`);

        return res.status(200).json({
          success: true,
          valid: true,
          isSubscribed: false,
          subscriber_id: subscriberId,
          subscription_status: 'pending',
          status: 'pending',
          entitlementActive: false,
          subscription: {
            status: 'pending',
            entitlementActive: false,
            frequency: savedRecord.frequency,
            phoneMasked: savedRecord.phoneMasked,
            subscribedAt: null,
          },
          // "Pending" means the operator has not finished charging yet. Usually that takes
          // seconds; it stays pending only if the balance is too low. It is NOT a failure.
          message: 'ওটিপি যাচাই হয়েছে। আপনার অপারেটর এখন চার্জ নিশ্চিত করছে, সাধারণত এক মিনিটের মধ্যে হয়ে যায়।',
          messageEn: 'OTP verified. Your operator is confirming the charge; this usually takes less than a minute.',
        });
      } else {
        console.warn(`[SubscriptionController] OTP verified but subscription status not active: ${rawStatus}`);
        return res.status(400).json({
          success: false,
          valid: false,
          isSubscribed: false,
          status: normalizedStatus,
          entitlementActive: false,
          error: 'SUBSCRIPTION_NOT_ACTIVE',
          message: `Subscription returned status: ${rawStatus}`,
        });
      }
    } catch (err) {
      console.error('[SubscriptionController] verifyOtp error:', err.message);
      const statusCode = err.status || 400;
      return res.status(statusCode).json({
        success: false,
        error: err.data?.error || 'OTP_VERIFICATION_FAILED',
        message: err.message || 'OTP verification failed. Please check the code and try again.',
      });
    }
  }

  /**
   * POST /subscription/unsubscribe and POST /appspro/unsubscribe
   */
  static async unsubscribe(req, res) {
    try {
      const uid = req.user.uid;
      const sub = await SubscriptionService.getSubscription(uid);

      if (!sub || !sub.phone) {
        return res.status(400).json({
          success: false,
          error: 'NO_ACTIVE_SUBSCRIPTION',
          message: 'No active subscription record found to cancel.',
        });
      }

      // Security: Only unsubscribe the phone linked to the authenticated user
      console.log(`[SubscriptionController] Processing unsubscribe for user ${uid}, phone: ${maskPhone(sub.phone)}`);
      
      try {
        const result = await AppsProService.unsubscribe(sub.phone, uid);
        // HTTP 200 alone is not a cancellation: AppsPro reports the operator's answer in
        // status_code. Unless it is confirmed, the user must not be told billing stopped.
        if (!unsubscribeConfirmed(result)) {
          console.error('[SubscriptionController] Unsubscribe not confirmed:', result && result.status_code, result && result.status_detail);
          return res.status(502).json({
            success: false,
            error: 'UNSUBSCRIBE_NOT_CONFIRMED',
            message: 'We could not confirm the cancellation with your mobile operator. You have NOT been unsubscribed yet. Please try again in a few minutes.',
          });
        }
      } catch (upstreamErr) {
        // Do NOT mark the subscription cancelled if the operator did not confirm it: the user
        // would believe billing stopped while the carrier keeps charging them daily.
        // Only explicit "already unsubscribed / not registered" answers are treated as success.
        const msg = String(upstreamErr.message || '').toLowerCase();
        const alreadyGone = upstreamErr.status === 404 ||
          msg.includes('not registered') || msg.includes('already unsubscribed') ||
          msg.includes('not subscribed') || msg.includes('unregistered');
        if (!alreadyGone) {
          console.error('[SubscriptionController] Upstream unsubscribe failed:', upstreamErr.message);
          return res.status(502).json({
            success: false,
            error: 'UNSUBSCRIBE_UPSTREAM_FAILED',
            message: 'We could not confirm the cancellation with your mobile operator. You have NOT been unsubscribed yet. Please try again in a few minutes.',
          });
        }
        console.warn('[SubscriptionController] Upstream reports subscriber already inactive:', upstreamErr.message);
      }

      const updatedRecord = await SubscriptionService.saveSubscription(uid, {
        status: 'cancelled',
        cancelledAt: new Date().toISOString(),
      });

      return res.status(200).json({
        success: true,
        valid: false,
        status: 'cancelled',
        message: 'Subscription has been cancelled successfully.',
        subscription: {
          status: updatedRecord.status,
          entitlementActive: false,
          cancelledAt: updatedRecord.cancelledAt,
        }
      });
    } catch (err) {
      console.error('[SubscriptionController] unsubscribe error:', err.message);
      return res.status(500).json({
        success: false,
        error: 'UNSUBSCRIBE_FAILED',
        message: 'Failed to cancel subscription. Please try again.',
      });
    }
  }

  /**
   * DELETE /subscription/account
   * Deletes the server-side data for the signed-in user (in-app account deletion).
   * Refuses while carrier billing is still running: deleting the record would hide a
   * subscription the operator keeps charging for. The app cancels it first, then retries.
   */
  static async deleteAccountData(req, res) {
    try {
      const uid = req.user.uid;
      const sub = await SubscriptionService.getSubscription(uid);

      if (sub && (sub.entitlementActive || sub.status === 'active' || sub.status === 'pending')) {
        return res.status(409).json({
          success: false,
          error: 'SUBSCRIPTION_STILL_ACTIVE',
          message: 'Cancel the subscription before deleting the account, so your operator stops charging you.',
        });
      }

      // A user who ever subscribed left their phone number at AppsPro, tied to this uid as
      // external_user_id. Ask AppsPro to scrub it before deleting our own copy; if that fails,
      // delete nothing so the user can retry instead of being told everything is gone.
      if (sub) {
        try {
          await AppsProService.deleteSubscriberByExternalId(uid);
        } catch (scrubErr) {
          console.error('[SubscriptionController] AppsPro scrub failed:', scrubErr.message);
          return res.status(502).json({
            success: false,
            error: 'BILLING_DATA_DELETE_FAILED',
            message: 'আপনার নম্বর বিল-প্রদানকারী (AppsPro) থেকে মোছা যায়নি। কিছুক্ষণ পরে আবার চেষ্টা করুন।',
            messageEn: 'Could not remove your number from the billing provider (AppsPro). Please try again later.',
          });
        }
      }

      await SubscriptionService.deleteSubscription(uid);
      await SubscriptionService.deleteUserBackup(uid);
      return res.status(200).json({ success: true, deleted: Boolean(sub) });
    } catch (err) {
      console.error('[SubscriptionController] deleteAccountData error:', err.message);
      return res.status(500).json({
        success: false,
        error: 'ACCOUNT_DELETE_FAILED',
        message: 'Could not delete your account data. Please try again.',
      });
    }
  }
}

module.exports = {
  SubscriptionController,
  normalizeBangladeshPhone,
  phoneFromSubscriberId,
  unsubscribeConfirmed,
  _pendingOtps: pendingOtps, // tests only
};
