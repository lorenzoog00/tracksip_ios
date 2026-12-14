const {Timestamp} = require("firebase-admin/firestore");
const {markNightEnded} = require("./live-activity");

// The app's own rule for a night nobody touches (IdleNight.swift), applied
// here too: the app can only end a night when it runs, so friends kept
// seeing someone "out" the next day until that person opened the app. Seven
// hours with nothing logged (no drink, water or food, no "I'm still out")
// end a night at its last activity plus an hour.
const IDLE_MS = 7 * 3600000;
const TAIL_MS = 3600000;
// Only nights that started in the last 31 h are looked at, which keeps each
// run's read to about a day of nights; an older one is left to the app.
const LOOKBACK_MS = 31 * 3600000;
// How long friends see a night after it ends (SharedNight.lifetime).
const SHARED_LIFETIME_MS = 24 * 3600000;
// A run stops taking on more nights after this long (its timeout is 300 s);
// the next run, 15 minutes later, finds the rest still open.
const RUN_BUDGET_MS = 240 * 1000;
// Firestore's FAILED_PRECONDITION: the query's index is missing or still
// building, as it is for a while after the deploy that adds it.
const FAILED_PRECONDITION = 9;
// The app's nights; a collection group also matches any other collection of
// that name.
const NIGHT_PATH = /^users\/([^/]+)\/night_events\/([^/]+)$/;

/**
 * Whether a night has ended: it has any ended_at, as the app reads it.
 * @param {object} night the night_events data
 * @return {boolean}
 */
function hasEnded(night) {
  return night.ended_at !== undefined && night.ended_at !== null;
}

/**
 * A night's last sign of life, counted as the app counts it
 * (AppState.idleSince): its start, or when it was entered, for a night logged
 * after it began; the last activity the app recorded (active_at, written
 * after every drink, water, food and "I'm still out"); and its latest drink,
 * for builds from before active_at.
 * @param {object} night the night_events data
 * @param {number[]} [drinkTimes] the timestamp_ms of the night's drinks
 * @return {number} ms; NaN-free, -Infinity when there is no time at all
 */
function lastActivity(night, drinkTimes = []) {
  const times = [night.started_at, night.created_at, night.active_at,
    ...drinkTimes].filter((t) => typeof t === "number" && Number.isFinite(t));
  return Math.max(...times);
}

/**
 * When an open night ends for being idle: its last activity plus TAIL_MS,
 * once IDLE_MS have passed since; null while it may still go on.
 * @param {number} last its last activity, ms
 * @param {number} now ms
 * @return {?number} ms
 */
function idleEndAt(last, now) {
  if (!Number.isFinite(last) || now - last < IDLE_MS) return null;
  return last + TAIL_MS;
}

/**
 * Whether shared_nights/{uid} still shows this night, open. The app keys a
 * shared night by its start in whole seconds (SharedNight.wholeSecond) while
 * night_events can keep fractions of a second from older builds, so the two
 * starts are compared to the second. The shared start must be whole ms: the
 * ended copy is named after it.
 * @param {?object} shared the shared_nights/{uid} data, or null for none
 * @param {object} night the night_events data
 * @return {boolean}
 */
function showsOpenNight(shared, night) {
  return !!shared && Number.isSafeInteger(shared.started_at) &&
    Math.floor(shared.started_at / 1000) ===
      Math.floor(night.started_at / 1000) &&
    (shared.ended_at === undefined || shared.ended_at === null);
}

/**
 * The shared night as the app writes it once the night has ended
 * (SharedNight.build with the end, then firestoreData): everything as it
 * was, ended_at in whole ms, and on friends' feeds for a day from the end.
 * The app writes this same data to the main doc and to the ended copy.
 * @param {object} shared the shared_nights/{uid} data
 * @param {number} endMs when the night ended
 * @return {object}
 */
function endedSharedNight(shared, endMs) {
  return {
    ...shared,
    ended_at: Math.round(endMs),
    expires_at: Timestamp.fromMillis(endMs + SHARED_LIFETIME_MS),
  };
}

/**
 * Ends one night if it is still open and idle. Everything is read again in
 * the transaction, so a drink, an "I'm still out" or an end from the app that
 * lands meanwhile wins. Writes what the app writes when it ends a night
 * itself: ended_at on the night, here with ended_by "idle" (the app words
 * that end as "Nothing logged for 7 hours"); and, while shared_nights/{uid}
 * still shows that night open, the ended night on it and in its ended copy
 * (FirebaseManager.writeSharedNight). An incognito night has no shared night
 * of its own, and a night already past its day on friends' feeds is not put
 * back on them, as the app wouldn't (unexpiredSharedNight). That night's Live
 * Activity is marked for the job that ends it (live-activity.js). An account
 * being deleted is left to the deletion.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night's owner
 * @param {object} params.eventRef users/{uid}/night_events/{eventId}
 * @param {number} params.now ms
 * @return {Promise<?number>} the end it was given, or null if left as it was
 */
async function endNight({db, uid, eventRef, now}) {
  const sharedRef = db.doc(`shared_nights/${uid}`);
  const drinks = db.collection(`users/${uid}/drink_entries`)
      .where("event_id", "==", eventRef.id);
  return db.runTransaction(async (tx) => {
    const [event, deleting, drinkSnaps, sharedSnap, live] = await Promise.all([
      tx.get(eventRef),
      tx.get(db.doc(`account_deletions/${uid}`)),
      tx.get(drinks),
      tx.get(sharedRef),
      tx.get(db.doc(`live_activities/${uid}`)),
    ]);
    if (!event.exists || deleting.exists) return null;
    const night = event.data();
    if (hasEnded(night)) return null;
    const drinkTimes = drinkSnaps.docs.map((d) => d.data().timestamp_ms);
    const end = idleEndAt(lastActivity(night, drinkTimes), now);
    if (end === null) return null;

    tx.update(eventRef, {ended_at: end, ended_by: "idle"});
    const shared = sharedSnap.exists ? sharedSnap.data() : null;
    if (night.incognito !== true && showsOpenNight(shared, night) &&
        end + SHARED_LIFETIME_MS > now) {
      const ended = endedSharedNight(shared, end);
      // ended_at is set, so notifyFriendsOfNight sees no new night here.
      tx.update(sharedRef, {
        ended_at: ended.ended_at, expires_at: ended.expires_at,
      });
      tx.set(db.doc(`shared_nights/${uid}/ended/${shared.started_at}`), ended);
    }
    markNightEnded({
      tx, snap: live, eventId: eventRef.id, endedAtMs: Math.round(end),
    });
    return end;
  });
}

/**
 * One run of the scheduled job: ends every night that started 7 to 31 h ago
 * and has been idle for 7 h. A night whose own fields show activity within
 * the last 7 h is passed over without reading its drinks. Until the
 * collection-group index on night_events.started_at is built (a while after
 * the deploy that adds it) the query fails with FAILED_PRECONDITION; the run
 * logs that and ends, and a later run catches up.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {number} [params.now] ms
 * @param {Function} [params.clock] () => ms, for the run's time budget
 * @return {Promise<{checked: number, ended: number}>}
 */
async function endIdleNights({db, now = Date.now(), clock = Date.now}) {
  const start = clock();
  let candidates;
  try {
    candidates = await db.collectionGroup("night_events")
        .where("started_at", ">=", now - LOOKBACK_MS)
        .where("started_at", "<=", now - IDLE_MS)
        .select("started_at", "created_at", "active_at", "ended_at")
        .get();
  } catch (error) {
    if (error && error.code === FAILED_PRECONDITION) {
      console.warn("endIdleNights: index not ready, skipping this run",
          error.message);
      return {checked: 0, ended: 0};
    }
    throw error;
  }
  let ended = 0;
  for (const snap of candidates.docs) {
    if (clock() - start >= RUN_BUDGET_MS) break;
    const path = NIGHT_PATH.exec(snap.ref.path);
    const night = snap.data();
    if (!path || hasEnded(night) ||
        idleEndAt(lastActivity(night), now) === null) {
      continue;
    }
    try {
      const end = await endNight({db, uid: path[1], eventRef: snap.ref, now});
      if (end !== null) ended++;
    } catch (error) {
      // One night must not hold up the others; the next run tries it again.
      console.error("endIdleNights: a night failed",
          {uid: path[1], eventId: path[2]}, error);
    }
  }
  if (ended > 0) {
    console.log("endIdleNights", {checked: candidates.size, ended});
  }
  return {checked: candidates.size, ended};
}

module.exports = {
  IDLE_MS, TAIL_MS, LOOKBACK_MS, SHARED_LIFETIME_MS,
  hasEnded, lastActivity, idleEndAt, showsOpenNight, endedSharedNight,
  endNight, endIdleNights,
};
