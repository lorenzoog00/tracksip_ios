const http2 = require("node:http2");
const crypto = require("node:crypto");
const {HttpsError} = require("firebase-functions/v2/https");

// Keeps the lock-screen BAC current while the app is asleep. iOS never runs
// the Live Activity's own code, so its number only changes when the app runs
// or a push arrives. The app sends its projected BAC curve (one value every
// five minutes until sober) plus the activity's push token; a scheduled job
// pushes the value for "now". The server does no BAC maths of its own, so the
// lock screen always matches the app's model.
//
// A night can also end while the app sleeps (night-end.js ends idle nights),
// so a doc outlives its curve: once the curve runs out it is marked final
// and gets no more updates, and when its night ends the job sends the push
// that ends the activity and takes it off the lock screen.

const COLLECTION = "live_activities";
const MAX_SAMPLES = 300;
const MAX_TEMPLATE_BYTES = 3000; // APNs caps a Live Activity payload at 4 KB.
const APPLE_EPOCH_OFFSET = 978307200; // 2001-01-01 in Unix seconds.
// How long a pushed value is good for. Apple marks the card as outdated past
// it, so it is the room the card has to miss a push: unhurried pushes arrive
// when the system sees fit, and a BAC moves about 0.005 in twenty minutes.
const STALE_AFTER_SECONDS = 1200;
// Apple gives each app an hourly budget of ActivityKit pushes and only the
// urgent ones count towards it: "If you exceed the budget, the system may
// throttle your ActivityKit push notifications", and a throttled card stops
// moving. Twelve urgent pushes an hour, all night, spends that budget on a
// curve that is in no hurry, so most runs now go out unhurried and one in
// three is urgent, the mix Apple asks for. Urgently often enough that the
// card is refreshed inside STALE_AFTER_SECONDS even if iOS holds every
// unhurried push. The push that ends an activity is always urgent.
const URGENT_PRIORITY = "10";
const UNHURRIED_PRIORITY = "5";
// The job's own cadence, from its schedule in index.js.
const RUN_EVERY_MINUTES = 5;
const URGENT_EVERY_MINUTES = 15;
// A doc the app hasn't synced for this long goes, whatever its state, so
// docs never pile up. By then iOS has long ended the activity on its own (it
// ends one after 8 h, and takes it off the lock screen within 4 more).
const STALE_DOC_MS = 24 * 3600 * 1000;
// Firestore's FAILED_PRECONDITION and NOT_FOUND: a write conditioned on the
// doc being as it was read found it changed or gone.
const DOC_CHANGED = new Set([9, 5]);

/**
 * @param {string} message
 * @return {HttpsError}
 */
function invalid(message) {
  return new HttpsError("invalid-argument", message);
}

/**
 * Checks an APNs device token and environment, shared by every push feature.
 * @param {*} token the hex token
 * @param {*} environment "production" or "sandbox"
 */
function validatePushToken(token, environment) {
  if (typeof token !== "string" || !/^[0-9a-f]{32,400}$/.test(token)) {
    throw invalid("Invalid push token.");
  }
  if (environment !== "production" && environment !== "sandbox") {
    throw invalid("Invalid environment.");
  }
}

/**
 * Checks a syncLiveActivity request. Returns null when the client is telling
 * the server to stop (no token or no curve), else the document to store.
 * @param {object} data the callable payload
 * @return {?object} the document, or null to delete
 */
function parseSync(data) {
  if (!data || typeof data !== "object") throw invalid("Invalid request.");
  const {token, template, samples, environment} = data;
  if (token == null || !Array.isArray(samples) || samples.length === 0) {
    return null;
  }
  validatePushToken(token, environment);
  if (!template || typeof template !== "object" || Array.isArray(template)) {
    throw invalid("Invalid template.");
  }
  if (Buffer.byteLength(JSON.stringify(template)) > MAX_TEMPLATE_BYTES) {
    throw invalid("Template too large.");
  }
  if (samples.length > MAX_SAMPLES) throw invalid("Too many samples.");
  const clean = samples.map((s) => {
    if (!s || typeof s !== "object") throw invalid("Invalid sample.");
    const {t, b, s: stage, c} = s;
    if (!Number.isFinite(t) || !Number.isFinite(b) || b < 0 || b > 1) {
      throw invalid("Invalid sample.");
    }
    if (typeof stage !== "string" || stage.length > 40) {
      throw invalid("Invalid sample.");
    }
    if (typeof c !== "string" || !/^#[0-9A-Fa-f]{6}$/.test(c)) {
      throw invalid("Invalid sample.");
    }
    return {t, b, s: stage, c};
  });
  for (let i = 1; i < clean.length; i++) {
    if (clean[i].t <= clean[i - 1].t) throw invalid("Samples out of order.");
  }
  return {
    token,
    environment,
    template,
    samples: clean,
    expiresAt: (clean[clean.length - 1].t + STALE_AFTER_SECONDS) * 1000,
  };
}

/**
 * The lock-screen state for `nowSeconds`: the template with BAC interpolated
 * between the two samples around now, and the stage of the sample just before.
 * `final` is true once the curve has run out (sober), the last push to send.
 * @param {object} doc the stored document
 * @param {number} nowSeconds Unix time
 * @return {{state: object, final: boolean}}
 */
function stateAt(doc, nowSeconds) {
  const samples = doc.samples;
  let i = 0;
  while (i + 1 < samples.length && samples[i + 1].t <= nowSeconds) i++;
  const at = samples[i];
  const next = samples[i + 1];
  let bac = at.b;
  if (next && nowSeconds > at.t) {
    const f = (nowSeconds - at.t) / (next.t - at.t);
    bac = at.b + (next.b - at.b) * f;
  }
  const final = !next && nowSeconds >= at.t;
  const state = {...doc.template};
  state.bac = Math.max(0, Math.round(bac * 100000) / 100000);
  state.stageName = at.s;
  state.stageColorHex = at.c;
  state.updatedAt = nowSeconds - APPLE_EPOCH_OFFSET;
  if (typeof doc.template.startedAt === "number") {
    const started = doc.template.startedAt + APPLE_EPOCH_OFFSET;
    state.elapsedMinutes = Math.max(0, Math.floor((nowSeconds - started) / 60));
  }
  return {state, final};
}

/**
 * The APNs request body for a Live Activity update.
 * @param {object} state the ContentState, with dates as Apple-epoch seconds
 * @param {number} nowSeconds Unix time
 * @return {object}
 */
function apnsPayload(state, nowSeconds) {
  return {
    "aps": {
      "timestamp": nowSeconds,
      "event": "update",
      "content-state": state,
      "stale-date": nowSeconds + STALE_AFTER_SECONDS,
    },
  };
}

/**
 * The APNs request body that ends a Live Activity and takes it off the lock
 * screen now, as the app's own end does (dismissalPolicy .immediate). iOS
 * wants a final content state with it; it is the state for now, like an
 * update's.
 * @param {object} state the ContentState, with dates as Apple-epoch seconds
 * @param {number} nowSeconds Unix time
 * @return {object}
 */
function apnsEndPayload(state, nowSeconds) {
  return {
    "aps": {
      "timestamp": nowSeconds,
      "event": "end",
      "content-state": state,
      "dismissal-date": nowSeconds,
    },
  };
}

/**
 * A provider token for APNs (ES256 JWT). Apple wants it refreshed at most
 * every 60 minutes, and not more often than every 20.
 * @param {{key: string, keyId: string, teamId: string, nowSeconds: number}} o
 * @return {string}
 */
function apnsJwt({key, keyId, teamId, nowSeconds}) {
  const b64 = (obj) => Buffer.from(JSON.stringify(obj)).toString("base64url");
  const body = `${b64({alg: "ES256", kid: keyId})}.${b64({
    iss: teamId,
    iat: nowSeconds,
  })}`;
  const sig = crypto.sign("sha256", Buffer.from(body), {
    key,
    dsaEncoding: "ieee-p1363",
  });
  return `${body}.${sig.toString("base64url")}`;
}

/**
 * The HTTP/2 request headers for one APNs push.
 * @param {{jwt: string, topic: string, token: string, pushType: ?string,
 * priority: ?string}} o
 * @return {object}
 */
function apnsHeaders({jwt, topic, token, pushType = "liveactivity",
  priority = URGENT_PRIORITY}) {
  return {
    ":method": "POST",
    ":path": `/3/device/${token}`,
    "authorization": `bearer ${jwt}`,
    "apns-push-type": pushType,
    "apns-topic": topic,
    "apns-priority": priority,
    "content-type": "application/json",
  };
}

/**
 * Sends pushes over one HTTP/2 connection per APNs environment.
 * @param {{jwt: string, topic: string, pushType: ?string}} o
 * @return {{send: Function, close: Function}}
 */
function apnsClient({jwt, topic, pushType = "liveactivity"}) {
  const sessions = {};
  const session = (environment) => {
    if (!sessions[environment]) {
      const host = environment === "sandbox" ?
        "https://api.sandbox.push.apple.com" :
        "https://api.push.apple.com";
      sessions[environment] = http2.connect(host);
      sessions[environment].on("error", () => {});
    }
    return sessions[environment];
  };
  const send = (environment, token, payload,
      priority = URGENT_PRIORITY) => new Promise((resolve) => {
    const req = session(environment).request(
        apnsHeaders({jwt, topic, token, pushType, priority}),
    );
    let status = 0;
    let body = "";
    req.setTimeout(10000, () => req.close());
    req.on("response", (headers) => {
      status = headers[":status"];
    });
    req.on("data", (chunk) => {
      body += chunk;
    });
    req.on("end", () => {
      let reason = "";
      try {
        reason = JSON.parse(body).reason || "";
      } catch (_) {
        // empty body on success
      }
      resolve({status, reason});
    });
    req.on("error", () => resolve({status: 0, reason: "network"}));
    req.end(JSON.stringify(payload));
  });
  const close = () => Object.values(sessions).forEach((s) => s.close());
  return {send, close};
}

/**
 * APNs answers that mean the token will never work again.
 * @param {{status: number, reason: string}} result
 * @return {boolean}
 */
function tokenIsDead({status, reason}) {
  return status === 410 ||
    reason === "BadDeviceToken" ||
    reason === "DeviceTokenNotForTopic" ||
    reason === "ExpiredToken";
}

/**
 * APNs answers worth sending the same push again later: no answer at all,
 * our own credentials refused (fixing them makes it go through), too many
 * requests, or a server error. Anything else will be the same next time.
 * @param {{status: number}} result
 * @return {boolean}
 */
function mayRetry({status}) {
  return status === 0 || status === 403 || status === 429 || status >= 500;
}

/**
 * Whether a doc can go whatever its state: not synced by the app for
 * STALE_DOC_MS (or, without a sync time, past its curve that long).
 * @param {object} doc the stored document
 * @param {number} nowMs
 * @return {boolean}
 */
function isStale(doc, nowMs) {
  const touched = Number.isFinite(doc.updatedAt) ?
    doc.updatedAt : doc.expiresAt;
  return !(nowMs - touched < STALE_DOC_MS);
}

/**
 * Runs a write conditioned on the doc being as it was read. False when the
 * doc had changed or gone meanwhile: the write is dropped and the next run
 * sees the doc as it is then.
 * @param {Function} write () => Promise
 * @return {Promise<boolean>} whether it was written
 */
async function ifUnchanged(write) {
  try {
    await write();
    return true;
  } catch (error) {
    if (error && DOC_CHANGED.has(error.code)) return false;
    throw error;
  }
}

/**
 * Asks the next run of the job to end this person's Live Activity, because
 * its night ended while the app wasn't running (night-end.js). Only a doc of
 * that night is marked: there is one doc per person, and it may already
 * belong to a newer night. Written in the transaction that ends the night.
 * @param {object} params
 * @param {object} params.tx the transaction
 * @param {object} params.snap live_activities/{uid}, read in that transaction
 * @param {string} params.eventId the night that ended
 * @param {number} params.endedAtMs when it ended
 * @return {boolean} whether the doc was marked
 */
function markNightEnded({tx, snap, eventId, endedAtMs}) {
  const doc = snap.exists ? snap.data() : null;
  if (!doc || !doc.template || doc.template.eventId !== eventId) return false;
  tx.update(snap.ref, {endedAt: endedAtMs});
  return true;
}

/**
 * Stores (or clears) a user's lock-screen curve.
 * @param {{db: object, uid: string, data: object}} o
 * @return {Promise<object>}
 */
async function syncLiveActivity({db, uid, data}) {
  const doc = parseSync(data);
  const ref = db.collection(COLLECTION).doc(uid);
  if (!doc) {
    await ref.delete();
    return {ok: true, active: false};
  }
  await ref.set({...doc, updatedAt: Date.now()});
  return {ok: true, active: true};
}

/**
 * Whether this run's updates go out urgently. One run in three, so a card
 * whose unhurried pushes the system held is refreshed within a quarter of an
 * hour, before the value it shows goes stale.
 * @param {number} nowSeconds Unix time
 * @return {boolean}
 */
function isUrgentRun(nowSeconds) {
  return Math.floor(nowSeconds / 60) % URGENT_EVERY_MINUTES < RUN_EVERY_MINUTES;
}

/**
 * One run of the scheduled job. A doc whose night has ended gets the push
 * that ends its activity, and goes once APNs has taken it (or won't, ever).
 * Every other doc with its curve still running gets the value for now; the
 * last value marks it final, and a final doc waits, with no more pushes, for
 * its night to end. A doc goes too when its token dies or it is stale.
 * Every doc is read each run: there are a few, at most one per person who
 * had a night in the last day.
 * @param {{db: object, nowMs: number, send: Function}} o
 * @return {Promise<{sent: number, ended: number, removed: number}>}
 */
async function pushDue({db, nowMs, send}) {
  const nowSeconds = Math.floor(nowMs / 1000);
  const priority = isUrgentRun(nowSeconds) ?
    URGENT_PRIORITY : UNHURRIED_PRIORITY;
  const all = await db.collection(COLLECTION).get();
  let sent = 0;
  let ended = 0;
  let removed = 0;
  await Promise.all(all.docs.map(async (d) => {
    const doc = d.data();
    // The app may sync a new curve while a push is out (a drink after
    // sobering up): what this run writes must not land on that one.
    const unchanged = {lastUpdateTime: d.updateTime};
    const remove = async () => {
      if (await ifUnchanged(() => d.ref.delete(unchanged))) removed++;
    };
    if (isStale(doc, nowMs)) return remove();
    if (Number.isFinite(doc.endedAt)) {
      const result = await send(doc.environment, doc.token,
          apnsEndPayload(stateAt(doc, nowSeconds).state, nowSeconds),
          URGENT_PRIORITY);
      if (result.status === 200) ended++;
      if (!mayRetry(result)) await remove();
      return;
    }
    if (doc.final === true || !(doc.expiresAt > nowMs)) return;
    const {state, final} = stateAt(doc, nowSeconds);
    const result = await send(
        doc.environment, doc.token, apnsPayload(state, nowSeconds), priority);
    if (result.status === 200) sent++;
    if (tokenIsDead(result)) return remove();
    if (final) {
      await ifUnchanged(() => d.ref.update({final: true}, unchanged));
    }
  }));
  return {sent, ended, removed};
}

module.exports = {
  COLLECTION,
  APPLE_EPOCH_OFFSET,
  STALE_DOC_MS,
  parseSync,
  validatePushToken,
  apnsHeaders,
  stateAt,
  apnsPayload,
  apnsEndPayload,
  apnsJwt,
  isUrgentRun,
  STALE_AFTER_SECONDS,
  apnsClient,
  tokenIsDead,
  mayRetry,
  markNightEnded,
  syncLiveActivity,
  pushDue,
};
