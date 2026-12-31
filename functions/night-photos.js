const crypto = require("node:crypto");
const {HttpsError} = require("firebase-functions/v2/https");
const {FieldValue, Timestamp} = require("firebase-admin/firestore");
const {BAD_IMAGE, decodeJpeg, isRejected, avatarUrl} = require("./avatar");
const {isValidId} = require("./social");
const {
  goneNightOfMainDoc, goneNightOfEndedCopy, loadNight, visibleNight,
  nightRanOut,
} = require("./interactions");
const {deleteItemsOfThread, retireItemsOfThread} = require("./activity");
const feedPhotosModule = require("./feed-photos");

const MAIN_MAX_BYTES = 1500000;
const INSET_MAX_BYTES = 512 * 1024;
const MAX_POSTS_PER_NIGHT = 50;
// SafeSearch calls a night may make, rejected photos included: each costs
// Vision whether or not it is stored.
const MAX_ATTEMPTS_PER_NIGHT = 2 * MAX_POSTS_PER_NIGHT;
// And per person, across nights (a client can start nights at will): this
// many in a 24 h window that starts with its first attempt.
const MAX_ATTEMPTS_PER_WINDOW = 200;
const ATTEMPT_WINDOW_MS = 24 * 60 * 60 * 1000;
// The caller's doc (night_photos/{uid}) is collected by TTL this long after
// its window started, when neither the window nor the gap matters any more.
const USER_DOC_TTL_MS = 48 * 60 * 60 * 1000;
// Between any two attempts of one person, whatever the night.
const MIN_GAP_MS = 5000;
const TAKEN_BEFORE_START_MS = 60 * 1000;
const TAKEN_AHEAD_MS = 5 * 60 * 1000;
// A photo may be taken this long after its night ended. While the night goes
// on only TAKEN_AHEAD_MS bounds it, for phone clocks running fast.
const TAKEN_AFTER_END_MS = 60 * 1000;
const TTL_GRACE_MS = 48 * 60 * 60 * 1000;
const MAX_DRINK_NAME = 60;
const MAX_DRINK_ICON = 40;
const ORPHAN_AFTER_MS = 24 * 60 * 60 * 1000;
const REPORT_COPY_TTL_MS = 30 * 24 * 60 * 60 * 1000;
// One sweep run lists this many files a page and stops after this many files
// worked on or this long (its timeout is 540 s); the next day's run goes on
// from the cursor doc (server-only), as every step is idempotent.
const SWEEP_PAGE_SIZE = 500;
const SWEEP_MAX_FILES = 5000;
const SWEEP_MAX_MS = 400 * 1000;
const SWEEP_CURSOR = "sweeps/night_photos";
// The app makes each photo's id like a Firestore auto id; it names the post
// doc and the files, so a retried post finds the first one.
const PHOTO_ID_LENGTH = 20;
// Every file a post may have: its two photos and their feed copies
// (feed-photos.js), {photoId}_{kind}.jpg next to each other.
const POST_FILES = ["main", "inset", "main_feed", "inset_feed"];
const FILE_NAME = new RegExp("^night_photos/([^/]+)/([0-9]+)/" +
    "([A-Za-z0-9]{20})_(main|inset)(_feed)?[.]jpg$");
// A file's URL carries its own token and never changes (a new photo is a new
// file), so a phone may keep what it downloaded for good.
const CACHE_CONTROL = "private, max-age=31536000, immutable";
const NOT_POSTABLE = "That photo can't be posted.";
const NIGHT_OVER = "This night is over.";
const PHOTO_LIMIT = "That's the photo limit for this night.";
const PHOTO_DELETED = "This photo was deleted.";

/**
 * The doc deleteNightPhoto leaves for a photo, so a post of it still in
 * flight does not land. Clients can't read it (no rule matches).
 * @param {string} uid the owner
 * @param {number} startedAt the night's started_at
 * @param {string} photoId
 * @return {string} the tombstone's path
 */
function tombstonePath(uid, startedAt, photoId) {
  return `night_photos/${uid}/nights/${startedAt}/deleted/${photoId}`;
}

/**
 * @param {string} message
 * @return {HttpsError}
 */
function invalid(message) {
  return new HttpsError("invalid-argument", message);
}

/**
 * Throws when the account is being deleted. Final (permission-denied), so
 * the app stops retrying the post, unlike social's failed-precondition.
 * @param {{exists: boolean}} marker the account_deletions/{uid} snapshot
 */
function assertMayPost(marker) {
  if (marker.exists) {
    throw new HttpsError("permission-denied", "This account is being deleted.");
  }
}

/**
 * Whether a value can be a night's started_at in a path: a positive safe
 * integer, so it prints as plain digits.
 * @param {*} value
 * @return {boolean}
 */
function isNightStart(value) {
  return Number.isSafeInteger(value) && value > 0;
}

/**
 * Optional short string: absent stays null, anything else must fit.
 * @param {*} value
 * @param {number} max
 * @param {string} label
 * @return {?string}
 */
function optionalText(value, max, label) {
  if (value === undefined || value === null) return null;
  if (typeof value !== "string" || value.length > max) {
    throw invalid(`Invalid ${label}.`);
  }
  return value;
}

/**
 * Validates the scalar fields of a post request.
 * @param {object} data the request payload
 * @param {number} now ms
 * @return {object} the cleaned values
 */
function validateScalars(data, now) {
  const {photoId, startedAt, takenAt, drinkNumber, bac} = data;
  if (!isValidId(photoId) || photoId.length !== PHOTO_ID_LENGTH) {
    throw invalid("Invalid photo.");
  }
  if (!isNightStart(startedAt)) throw invalid("Invalid night.");
  if (!Number.isFinite(takenAt) ||
      takenAt < startedAt - TAKEN_BEFORE_START_MS ||
      takenAt > now + TAKEN_AHEAD_MS) {
    throw invalid("Invalid photo time.");
  }
  if (!Number.isInteger(drinkNumber) || drinkNumber < 0 || drinkNumber > 999) {
    throw invalid("Invalid drink number.");
  }
  let bacValue = null;
  if (bac !== undefined && bac !== null) {
    if (typeof bac !== "number" || !(bac >= 0 && bac <= 0.6)) {
      throw invalid("Invalid BAC.");
    }
    bacValue = bac;
  }
  return {
    photoId,
    startedAt,
    takenAt,
    drinkNumber,
    bac: bacValue,
    drinkName: optionalText(data.drinkName, MAX_DRINK_NAME, "drink name"),
    drinkIcon: optionalText(data.drinkIcon, MAX_DRINK_ICON, "drink icon"),
  };
}

// Failures of the Vision call itself, no verdict billed: gRPC
// DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED, INTERNAL and UNAVAILABLE, and Node
// network errors.
const OUTAGE_CODES = new Set([
  4, 8, 13, 14,
  "ECONNRESET", "ECONNREFUSED", "ETIMEDOUT", "EAI_AGAIN", "ENOTFOUND",
  "ENETUNREACH", "EPIPE",
]);

/**
 * Runs SafeSearch on every image at once; fails closed. A rejected verdict,
 * or an image Vision gave no verdict on (BAD_IMAGE: garbage after a JPEG
 * header, say), is final (invalid-argument). Any other failure is
 * "unavailable"; only a real outage (no image got a verdict, and every
 * failure came from the call itself) runs onOutage, which gives the attempt
 * back, so a client can't make a billed check and have it refunded.
 * @param {object} params
 * @param {Function} params.safeSearch (Buffer) => verdict
 * @param {Buffer[]} params.images
 * @param {Function} params.onOutage () => Promise
 * @return {Promise<void>}
 */
async function assertAllClean({safeSearch, images, onOutage}) {
  const settled = await Promise.allSettled(images.map((image) =>
    safeSearch(image)));
  const verdicts = settled.filter((s) => s.status === "fulfilled")
      .map((s) => s.value);
  const failures = settled.filter((s) => s.status === "rejected")
      .map((s) => s.reason);
  if (verdicts.some(isRejected) ||
      failures.some((error) => error && error.code === BAD_IMAGE)) {
    throw invalid(NOT_POSTABLE);
  }
  if (failures.length === 0) return;
  console.error("night photo safeSearch failed", failures);
  if (verdicts.length === 0 &&
      failures.every((error) => error && OUTAGE_CODES.has(error.code))) {
    await onOutage();
  }
  throw new HttpsError("unavailable", "Couldn't check that photo. Try again.");
}

/**
 * Saves a JPEG with a download token and returns its public URL.
 * @param {object} bucket
 * @param {string} path
 * @param {Buffer} buffer
 * @param {number} now ms
 * @return {Promise<string>}
 */
async function saveJpeg(bucket, path, buffer, now) {
  const token = crypto.randomUUID();
  await bucket.file(path).save(buffer, {
    metadata: {
      contentType: "image/jpeg",
      cacheControl: CACHE_CONTROL,
      metadata: {firebaseStorageDownloadTokens: token},
    },
  });
  return avatarUrl({bucket: bucket.name, path, token, nowMs: now});
}

/**
 * A post's feed copies (feed-photos.js), or null when they couldn't be made:
 * the post then goes out with its originals only, which the app shows
 * instead. Never rejects, so it can run while the post goes on and be dropped
 * if the post stops.
 * @param {object} params
 * @param {Function} params.feedPhotos ({main, inset}) => copies
 * @param {Buffer} params.main the checked main photo
 * @param {?Buffer} params.inset the checked inset, or null
 * @return {Promise<?object>} {mainFeed, insetFeed, preview}, or null
 */
async function feedCopies({feedPhotos, main, inset}) {
  try {
    return await feedPhotos({main, inset});
  } catch (error) {
    console.error("night photo feed copies failed; posting without", error);
    return null;
  }
}

/**
 * Saves a post's feed copies next to its photos and returns the post doc's
 * fields for them: main_feed_url, inset_feed_url and preview, each only when
 * there. A copy that can't be saved is left out, and the app falls back to
 * the original, rather than failing a post whose photos are stored.
 * @param {object} params
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.base the post's path, without the file suffix
 * @param {Promise<?object>} params.copies what feedCopies made
 * @param {number} params.now ms
 * @return {Promise<object>} the fields, maybe none
 */
async function saveFeedCopies({bucket, base, copies, now}) {
  const made = await copies;
  if (!made) return {};
  const saved = await Promise.allSettled([
    saveJpeg(bucket, `${base}_main_feed.jpg`, made.mainFeed, now),
    made.insetFeed ?
      saveJpeg(bucket, `${base}_inset_feed.jpg`, made.insetFeed, now) : null,
  ]);
  const fields = {preview: made.preview};
  ["main_feed_url", "inset_feed_url"].forEach((field, i) => {
    if (saved[i].status === "rejected") {
      console.error(`night photo ${field} not saved; posting without`,
          saved[i].reason);
    } else if (saved[i].value) {
      fields[field] = saved[i].value;
    }
  });
  return fields;
}

/**
 * Reserves one SafeSearch attempt before Vision is called, so rejected
 * photos and parallel calls count too: on the night's counter, and on the
 * caller's own night_photos/{uid} doc (server-only), which a new, replaced
 * or incognito night can't reset. Refuses once the night holds
 * MAX_POSTS_PER_NIGHT posts or has made MAX_ATTEMPTS_PER_NIGHT attempts, or
 * the caller has made MAX_ATTEMPTS_PER_WINDOW in the current 24 h window
 * (final, out-of-range); or within MIN_GAP_MS of the caller's last attempt
 * on any night (worth a retry, resource-exhausted). The gap is reserved
 * with the attempt (last_at = now), so of calls made together only the
 * first reaches Vision. The deletion marker is re-read so a post racing
 * account deletion does not recreate the docs.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.deletingRef account_deletions/{uid}
 * @param {object} params.counterRef the night's counter doc
 * @param {object} params.userRef night_photos/{uid}
 * @param {number} params.now ms
 * @param {Timestamp} params.expiresAt the counter's TTL
 * @return {Promise<number>} the window the attempt was counted in, for
 *     refundAttempt
 */
async function reserveAttempt({db, deletingRef, counterRef, userRef, now,
  expiresAt}) {
  return db.runTransaction(async (tx) => {
    const [deleting, snap, userSnap] = await Promise.all([
      tx.get(deletingRef),
      tx.get(counterRef),
      tx.get(userRef),
    ]);
    assertMayPost(deleting);
    const counter = snap.exists ? snap.data() : {};
    const user = userSnap.exists ? userSnap.data() : {};
    const attempts = counter.attempts || 0;
    const newWindow = typeof user.window_start !== "number" ||
      now - user.window_start >= ATTEMPT_WINDOW_MS;
    const windowStart = newWindow ? now : user.window_start;
    const windowAttempts = newWindow ? 0 : user.window_attempts || 0;
    if ((counter.count || 0) >= MAX_POSTS_PER_NIGHT ||
        attempts >= MAX_ATTEMPTS_PER_NIGHT ||
        windowAttempts >= MAX_ATTEMPTS_PER_WINDOW) {
      throw new HttpsError("out-of-range", PHOTO_LIMIT);
    }
    if (typeof user.last_at === "number" && now - user.last_at < MIN_GAP_MS) {
      throw new HttpsError("resource-exhausted", "Slow down a little.");
    }
    tx.set(counterRef, {attempts: attempts + 1, expires_at: expiresAt},
        {merge: true});
    tx.set(userRef, {
      last_at: now,
      window_start: windowStart,
      window_attempts: windowAttempts + 1,
      expires_at: Timestamp.fromMillis(windowStart + USER_DOC_TTL_MS),
    });
    return windowStart;
  });
}

/**
 * Gives back an attempt reserveAttempt took, when Vision was down and no
 * image got a verdict (see assertAllClean), so an outage doesn't use up the
 * caps: one attempt off the night and off the caller's window (if that
 * window still runs). The gap is never given back: the 5 s spacing still
 * applies. Best effort: a failure is logged, and the attempt stays counted.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.counterRef the night's counter doc
 * @param {object} params.userRef night_photos/{uid}
 * @param {number} params.windowStart the window reserveAttempt counted in
 * @return {Promise<void>}
 */
async function refundAttempt({db, counterRef, userRef, windowStart}) {
  try {
    await db.runTransaction(async (tx) => {
      const [snap, userSnap] = await Promise.all([
        tx.get(counterRef),
        tx.get(userRef),
      ]);
      const attempts = snap.exists ? snap.data().attempts || 0 : 0;
      if (attempts > 0) {
        tx.set(counterRef, {attempts: attempts - 1}, {merge: true});
      }
      const user = userSnap.exists ? userSnap.data() : {};
      if (user.window_start === windowStart && user.window_attempts > 0) {
        tx.set(userRef, {window_attempts: user.window_attempts - 1},
            {merge: true});
      }
    });
  } catch (error) {
    console.error("night photo attempt refund failed", error);
  }
}

/**
 * What the app gets back for a stored post doc.
 * @param {string} id the photo id
 * @param {number} startedAt the night's started_at
 * @param {object} doc the post doc's data
 * @return {object} the post
 */
function postOf(id, startedAt, doc) {
  return {
    id,
    started_at: startedAt,
    taken_at: doc.taken_at,
    main_url: doc.main_url,
    main_feed_url: doc.main_feed_url ?? null,
    inset_url: doc.inset_url ?? null,
    inset_feed_url: doc.inset_feed_url ?? null,
    preview: doc.preview ?? null,
    drink_name: doc.drink_name ?? null,
    drink_icon: doc.drink_icon ?? null,
    drink_number: doc.drink_number,
    bac: doc.bac ?? null,
  };
}

/**
 * The caller's night a photo may go to: still visible (the main doc holds it
 * unexpired, or its unexpired ended copy exists) and, once it has ended, not
 * over when the photo was taken (a minute's grace after ended_at), so a
 * photo taken offline can follow once the night has ended. A live night
 * keeps validateScalars' bound of now + 5 min, for clock skew.
 * A night the main doc holds but that has expired is over, which is final.
 * With no unexpired trace of the night it may not be synced yet, or it is
 * incognito or deleted (nothing tells which): the app retries, bounded.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {Function} params.read (ref) => snapshot, plain or transactional
 * @param {string} params.uid the caller, the night's owner
 * @param {number} params.startedAt the night's started_at
 * @param {number} params.takenAt when the photo was taken, ms
 * @param {number} params.now ms
 * @return {Promise<object>} the night data (main doc or ended copy)
 */
async function postableNight({db, read, uid, startedAt, takenAt, now}) {
  const reads = new Map();
  const once = (ref) => {
    if (!reads.has(ref.path)) reads.set(ref.path, read(ref));
    return reads.get(ref.path);
  };
  const night = await visibleNight({
    db, owner: uid, startedAt, now, read: once,
  });
  if (!night) {
    const main = await once(db.doc(`shared_nights/${uid}`));
    if (main.exists && main.data().started_at === startedAt) {
      throw new HttpsError("out-of-range", NIGHT_OVER);
    }
    throw new HttpsError("failed-precondition", "Start a night to post.");
  }
  const ended = night.ended_at !== undefined && night.ended_at !== null;
  if (ended && takenAt > night.ended_at + TAKEN_AFTER_END_MS) {
    throw new HttpsError("out-of-range", NIGHT_OVER);
  }
  return night;
}

/**
 * Posts a photo to the caller's shared night while friends can see it.
 * Nothing is stored unless SafeSearch passes for every image; an outage
 * fails closed. The app makes the photo id, so a retried post returns the
 * stored one: no second check, attempt, slot or upload. Every SafeSearch
 * call first reserves an attempt (reserveAttempt), given back, without its
 * gap, only on a real Vision outage (assertAllClean, refundAttempt); an
 * image Vision can't read is final. The slot is taken only once both images
 * pass. The
 * slot transaction re-reads the deletion marker and the night, so a post
 * racing account deletion or going incognito
 * stores nothing. A photo deleted meanwhile (its tombstone) is refused
 * before SafeSearch and in the slot transaction. Right after the doc is
 * written the tombstone and the night are checked once more: a delete, or
 * the incognito cleanup, that ran during the upload found no doc, so the
 * post takes itself back. The feed copies are made from the checked images
 * while the slot is taken and stored with the photos; a post whose copies
 * couldn't be made or stored goes out without them.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the caller
 * @param {object} params.data the request payload
 * @param {Function} params.safeSearch (Buffer) => {adult, violence, racy}
 * @param {Function} [params.feedPhotos] ({main, inset}) => the feed copies
 * @param {number} [params.now] ms
 * @return {Promise<object>} the post
 */
async function postNightPhoto({db, bucket, uid, data, safeSearch,
  feedPhotos = feedPhotosModule.feedPhotos, now = Date.now()}) {
  const v = validateScalars(data || {}, now);
  const deletingRef = db.doc(`account_deletions/${uid}`);
  const counterRef = db.doc(`night_photos/${uid}/nights/${v.startedAt}`);
  const userRef = db.doc(`night_photos/${uid}`);
  const photoRef = db.doc(
      `night_photos/${uid}/nights/${v.startedAt}/photos/${v.photoId}`);
  const tombRef = db.doc(tombstonePath(uid, v.startedAt, v.photoId));
  const night = {db, uid, startedAt: v.startedAt, takenAt: v.takenAt, now};
  const refuseDeleted = (snap) => {
    if (snap.exists) throw new HttpsError("out-of-range", PHOTO_DELETED);
  };

  const [deleting, profile, existing, tomb] = await Promise.all([
    deletingRef.get(),
    db.doc(`public_profiles/${uid}`).get(),
    photoRef.get(),
    tombRef.get(),
  ]);
  assertMayPost(deleting);
  if (!profile.exists) {
    throw new HttpsError("permission-denied", "Pick a username first.");
  }
  const shownBefore = await postableNight({...night, read: (ref) => ref.get()});
  refuseDeleted(tomb);
  if (existing.exists) {
    return postOf(v.photoId, v.startedAt, existing.data());
  }

  const main = decodeJpeg(data.mainJpegBase64, MAIN_MAX_BYTES, NOT_POSTABLE);
  const hasInset = data.insetJpegBase64 !== undefined &&
    data.insetJpegBase64 !== null;
  const inset = hasInset ?
    decodeJpeg(data.insetJpegBase64, INSET_MAX_BYTES, NOT_POSTABLE) : null;
  const windowStart = await reserveAttempt({
    db, deletingRef, counterRef, userRef, now,
    expiresAt: Timestamp.fromMillis(
        shownBefore.expires_at.toMillis() + TTL_GRACE_MS),
  });
  await assertAllClean({
    safeSearch,
    images: [main, inset].filter(Boolean),
    onOutage: () => refundAttempt({db, counterRef, userRef, windowStart}),
  });
  // Started now, so sharp works while the slot transaction waits on the
  // network.
  const copies = feedCopies({feedPhotos, main, inset});

  let expiresAt;
  const stored = await db.runTransaction(async (tx) => {
    const read = (ref) => tx.get(ref);
    const [deletingNow, photo, counter, tombNow] = await Promise.all([
      read(deletingRef),
      read(photoRef),
      read(counterRef),
      read(tombRef),
    ]);
    assertMayPost(deletingNow);
    const shown = await postableNight({...night, read});
    refuseDeleted(tombNow);
    if (photo.exists) return photo.data();
    // The gap and the attempt cap were settled by reserveAttempt.
    const count = counter.exists ? counter.data().count || 0 : 0;
    if (count >= MAX_POSTS_PER_NIGHT) {
      throw new HttpsError("out-of-range", PHOTO_LIMIT);
    }
    expiresAt = Timestamp.fromMillis(
        shown.expires_at.toMillis() + TTL_GRACE_MS);
    tx.set(counterRef, {count: count + 1, expires_at: expiresAt},
        {merge: true});
    return null;
  });
  if (stored) return postOf(v.photoId, v.startedAt, stored);

  const base = `night_photos/${uid}/${v.startedAt}/${v.photoId}`;
  // All at once: one after another, the copies would add to the wait.
  const [mainUrl, insetUrl, feed] = await Promise.all([
    saveJpeg(bucket, `${base}_main.jpg`, main, now),
    inset ? saveJpeg(bucket, `${base}_inset.jpg`, inset, now) : null,
    saveFeedCopies({bucket, base, copies, now}),
  ]);

  const doc = {
    taken_at: v.takenAt,
    main_url: mainUrl,
    drink_number: v.drinkNumber,
    expires_at: expiresAt,
    ...feed,
  };
  if (insetUrl) doc.inset_url = insetUrl;
  if (v.drinkName !== null) doc.drink_name = v.drinkName;
  if (v.drinkIcon !== null) doc.drink_icon = v.drinkIcon;
  if (v.bac !== null) doc.bac = v.bac;
  await photoRef.set(doc);
  const [tombLate, shownLate] = await Promise.all([
    tombRef.get(),
    visibleNight({db, owner: uid, startedAt: v.startedAt, now}),
  ]);
  if (tombLate.exists || shownLate === null) {
    await removePost({
      db, bucket, uid, startedAt: v.startedAt, photoId: v.photoId,
    });
    // A night gone meanwhile may come back (a night change, incognito off):
    // worth a retry, which the app drops if the night is incognito.
    throw tombLate.exists ?
      new HttpsError("out-of-range", PHOTO_DELETED) :
      new HttpsError("failed-precondition", "Start a night to post.");
  }
  return postOf(v.photoId, v.startedAt, doc);
}

/**
 * Removes one post: its doc, its files (both photos and their feed copies)
 * and its comment thread. Idempotent.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the owner
 * @param {number} params.startedAt the night's started_at
 * @param {string} params.photoId
 * @return {Promise<void>}
 */
async function removePost({db, bucket, uid, startedAt, photoId}) {
  await db.doc(`night_photos/${uid}/nights/${startedAt}/photos/${photoId}`)
      .delete();
  const base = `night_photos/${uid}/${startedAt}/${photoId}`;
  for (const kind of POST_FILES) {
    await bucket.file(`${base}_${kind}.jpg`).delete({ignoreNotFound: true});
  }
  // The rows go first, so none opens a photo that is gone. A failure
  // propagates and the caller retries.
  const thread = `${uid}_${startedAt}_${photoId}`;
  await deleteItemsOfThread({db, thread});
  await db.recursiveDelete(db.doc(`night_threads/${thread}`));
}

/**
 * Deletes one of the caller's night photos: first a tombstone, so a post of
 * it still in flight does not land (see postNightPhoto), then the doc, its
 * files and the photo's comment thread. Idempotent. The post counter is not
 * decremented. The tombstone lives as long as a post of that night would
 * (night expiry + TTL_GRACE_MS), or TTL_GRACE_MS from now once the night is
 * no longer visible. Refused once the account is being deleted.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the caller
 * @param {{startedAt: number, photoId: string}} params.data
 * @param {number} [params.now] ms
 * @return {Promise<{status: string}>}
 */
async function deleteNightPhoto({db, bucket, uid, data, now = Date.now()}) {
  const {startedAt, photoId} = data || {};
  if (!isNightStart(startedAt)) throw invalid("Invalid night.");
  if (!isValidId(photoId)) throw invalid("Invalid photo.");
  // Account deletion removes every photo itself.
  assertMayPost(await db.doc(`account_deletions/${uid}`).get());

  const night = await visibleNight({db, owner: uid, startedAt, now});
  const from = night ? night.expires_at.toMillis() : now;
  await db.doc(tombstonePath(uid, startedAt, photoId)).set({
    deleted_at: now,
    expires_at: Timestamp.fromMillis(from + TTL_GRACE_MS),
  });
  await removePost({db, bucket, uid, startedAt, photoId});
  return {status: "deleted"};
}

/**
 * Deletes every file under a prefix. Another cleanup (the night trigger, the
 * ended-copy trigger, account deletion, the sweep) may delete the same files
 * meanwhile, so files already gone (404) are fine. With force, deleteFiles
 * tries every file and then rejects with the list of per-file errors; a
 * failed listing rejects with one error.
 * @param {object} bucket Cloud Storage bucket
 * @param {string} prefix
 * @return {Promise<void>}
 */
async function deletePrefix(bucket, prefix) {
  try {
    await bucket.deleteFiles({prefix, force: true});
  } catch (error) {
    const errors = Array.isArray(error) ? error : [error];
    if (errors.every((e) => e && e.code === 404)) return;
    throw error;
  }
}

/**
 * Deletes everything one night's photos left: post docs and counter, every
 * file of each post (by prefix, so feed copies too), and the photos' comment
 * threads (not the night's own thread, which interactions deletes).
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the night owner
 * @param {number} params.startedAt the night's started_at
 * @param {boolean} params.ranOut the night expired by itself: the bell's rows
 *     about its photos stay, without the photo
 * @return {Promise<void>}
 */
async function deletePhotosOfNight({db, bucket, uid, startedAt, ranOut}) {
  await db.recursiveDelete(db.doc(`night_photos/${uid}/nights/${startedAt}`));
  await deletePrefix(bucket, `night_photos/${uid}/${startedAt}/`);
  const threads = await db
      .collection("night_threads")
      .where("owner", "==", uid)
      .where("started_at", "==", startedAt)
      .get();
  for (const thread of threads.docs) {
    if (thread.data().photo_id === undefined) continue;
    const settle = ranOut ? retireItemsOfThread : deleteItemsOfThread;
    await settle({db, thread: thread.id});
    await db.recursiveDelete(thread.ref);
  }
}

/**
 * Photo counterpart of interactions.deleteThreadOfNight: runs when
 * shared_nights/{uid} is deleted, with the same "really gone" condition.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the night owner
 * @param {object|undefined} params.night the deleted doc's data, if any
 * @param {number} [params.now] current time in ms
 * @return {Promise<void>}
 */
async function deletePhotosOfDeletedNight(
    {db, bucket, uid, night, now = Date.now()}) {
  const startedAt = await goneNightOfMainDoc({db, uid, night, now});
  if (startedAt === null) return;
  await deletePhotosOfNight(
      {db, bucket, uid, startedAt, ranOut: nightRanOut(night, now)});
}

/**
 * Photo counterpart of interactions.deleteThreadOfEndedCopy: runs when
 * shared_nights/{uid}/ended/{started} is deleted, with the same condition.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the night owner
 * @param {string} params.started the copy's id: the night's started_at
 * @param {object|undefined} params.night the deleted copy's data, if any
 * @param {number} [params.now] current time in ms
 * @return {Promise<void>}
 */
async function deletePhotosOfDeletedEndedCopy(
    {db, bucket, uid, started, night, now = Date.now()}) {
  const startedAt = await goneNightOfEndedCopy({db, uid, started, now});
  if (startedAt === null) return;
  await deletePhotosOfNight(
      {db, bucket, uid, startedAt, ranOut: nightRanOut(night, now)});
}

/**
 * Account deletion: every photo post, counter and file of the account. The
 * photo threads go with deleteThreadsFor (they are owner-keyed too).
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the account
 * @return {Promise<void>}
 */
async function deleteAllPhotos({db, bucket, uid}) {
  await db.recursiveDelete(db.doc(`night_photos/${uid}`));
  await deletePrefix(bucket, `night_photos/${uid}/`);
}

/**
 * Calls visit on each file under a prefix (and within range, if given),
 * listing a page at a time, until the listing ends, time is up or visit
 * returns false (the run has had its share of work).
 * @param {object} params
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.prefix
 * @param {{startOffset: ?string, endOffset: ?string}} [params.range]
 *     names from startOffset (inclusive) to endOffset (exclusive)
 * @param {Function} params.outOfTime () => boolean
 * @param {Function} params.visit (file) => Promise<boolean>
 * @return {Promise<?string>} the name of the first file not visited, or null
 *     once the listing ended
 */
async function eachFile({bucket, prefix, range = {}, outOfTime, visit}) {
  let pageToken;
  do {
    const [files, next] = await bucket.getFiles({
      prefix, ...range, maxResults: SWEEP_PAGE_SIZE, pageToken,
      autoPaginate: false,
    });
    for (const file of files) {
      if (outOfTime() || !(await visit(file))) return file.name;
    }
    pageToken = next ? next.pageToken : undefined;
  } while (pageToken);
  return null;
}

/**
 * Deletes night photo files whose night is no longer visible (no main doc
 * holding it unexpired, no unexpired ended copy), or older than a day whose
 * post doc is gone (an upload that failed after the file was written, a
 * deletion that missed); report copies older than 30 days, with the post
 * fields their report copied. Names that do not parse are left.
 * A run does at most maxFiles files' worth of work (a lookup or a delete; a
 * file whose answers are cached costs nothing) and stops after maxMs.
 * Report copies go first, as there are few and they are due. night_photos/
 * goes on where the last run stopped (the cursor in sweeps/night_photos,
 * the first name not visited, saved even when a run fails) and wraps
 * around: from the cursor to the end, then from the start up to the cursor.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {number} [params.now] current time in ms
 * @param {Function} [params.clock] () => ms, for the run's time budget
 * @param {number} [params.maxFiles] files one run may work on
 * @param {number} [params.maxMs] how long one run goes on
 * @return {Promise<void>}
 */
async function sweepNightPhotos({db, bucket, now = Date.now(),
  clock = Date.now, maxFiles = SWEEP_MAX_FILES, maxMs = SWEEP_MAX_MS}) {
  const start = clock();
  const outOfTime = () => clock() - start >= maxMs;
  let worked = 0;
  // A file about to cost a lookup or a delete: false once the run is done.
  const takeWork = () => {
    if (worked >= maxFiles) return false;
    worked += 1;
    return true;
  };
  const age = (file) => now - Date.parse(file.metadata.timeCreated);

  await eachFile({bucket, prefix: "reports/photos/", outOfTime,
    visit: async (file) => {
      if (!(age(file) > REPORT_COPY_TTL_MS)) return true;
      if (!takeWork()) return false;
      await file.delete({ignoreNotFound: true});
      return true;
    }});
  // A post report's copied fields (drink, BAC, time) go with its files.
  if (!outOfTime()) {
    const due = await db.collection("reports")
        .where("post_copy_expires_at", "<", now).get();
    for (const report of due.docs) {
      await report.ref.update({
        post: FieldValue.delete(), post_copy_expires_at: FieldValue.delete(),
      });
    }
  }

  // Lookups are cached: a night has many files, a photo up to four.
  const shown = new Map();
  const exists = new Map();
  const visit = async (file) => {
    const match = FILE_NAME.exec(file.name);
    if (!match) return true;
    const [, uid, startedAt, photoId] = match;
    let taken = false;
    const work = () => taken || (taken = takeWork());
    const nightKey = `${uid}/${startedAt}`;
    if (!shown.has(nightKey)) {
      if (!work()) return false;
      shown.set(nightKey, visibleNight({
        db, owner: uid, startedAt: Number(startedAt), now,
      }).then((night) => night !== null));
    }
    let orphan = !(await shown.get(nightKey));
    if (!orphan && age(file) > ORPHAN_AFTER_MS) {
      const path = `night_photos/${uid}/nights/${startedAt}/photos/${photoId}`;
      if (!exists.has(path)) {
        if (!work()) return false;
        exists.set(path, db.doc(path).get().then((snap) => snap.exists));
      }
      orphan = !(await exists.get(path));
    }
    if (orphan) {
      if (!work()) return false;
      await file.delete({ignoreNotFound: true});
    }
    return true;
  };
  const cursorRef = db.doc(SWEEP_CURSOR);
  const cursor = await cursorRef.get();
  const after = cursor.exists ? cursor.data().after || null : null;
  const ranges = after === null ? [{}] :
    [{startOffset: after}, {endOffset: after}];
  // Saved however the run ends: a run that fails keeps its progress, and
  // the next one starts at the file it was on.
  let resumeAt = after;
  try {
    let stoppedAt = null;
    for (const range of ranges) {
      stoppedAt = await eachFile({
        bucket, prefix: "night_photos/", range, outOfTime,
        visit: (file) => {
          resumeAt = file.name;
          return visit(file);
        },
      });
      if (stoppedAt !== null) break;
    }
    resumeAt = stoppedAt;
  } finally {
    await cursorRef.set({after: resumeAt});
  }
}

/**
 * Copies a post's file for review. The copy would keep the original's
 * download token, so it is cleared: only the developer reads report copies.
 * @param {object} bucket Cloud Storage bucket
 * @param {string} from the post's file
 * @param {string} to the report copy
 * @return {Promise<void>}
 */
async function copyForReview(bucket, from, to) {
  const dest = bucket.file(to);
  await bucket.file(from).copy(dest);
  await dest.setMetadata({metadata: {firebaseStorageDownloadTokens: null}});
}

/**
 * The id of a person's report of one post, so each reporter reports a photo
 * once: {reporter}_{owner}_{startedAt}_{photoId}. Uids and photo ids have no
 * underscore, so it splits back unambiguously.
 * @param {object} params
 * @param {string} params.uid the reporter
 * @param {string} params.targetUid the post's owner
 * @param {{startedAt: number, photoId: string}} params.data the payload
 * @return {string} the report doc id
 */
function postReportId({uid, targetUid, data}) {
  const {startedAt, photoId} = data || {};
  if (!isNightStart(startedAt) || !isValidId(photoId)) {
    throw new HttpsError("invalid-argument", "That photo isn't valid.");
  }
  return `${uid}_${targetUid}_${startedAt}_${photoId}`;
}

/**
 * Finds the photo post a report is about and copies its files for review.
 * The reporter must still be able to see the night (friend, not blocked,
 * night visible) and the post must exist; the reported person is the night's
 * owner. Copies go to reports/photos/{reportId}/, without a download token;
 * the daily sweep deletes them, and the returned fields from the report,
 * after 30 days. A post without an inset has no inset copy.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the reporter
 * @param {string} params.targetUid the reported person, the post's owner
 * @param {{startedAt: number, photoId: string}} params.data the payload
 * @param {string} params.reportId the id the report doc will get
 * @return {Promise<object>} the fields stored on the report's post
 */
async function reportedPost({db, bucket, uid, targetUid, data, reportId}) {
  const {startedAt, photoId} = data;
  if (!isNightStart(startedAt) || !isValidId(photoId)) {
    throw new HttpsError("invalid-argument", "That photo isn't valid.");
  }
  await loadNight({db, owner: targetUid, startedAt, uid, now: Date.now()});
  const snap = await db.doc(
      `night_photos/${targetUid}/nights/${startedAt}/photos/${photoId}`).get();
  if (!snap.exists) {
    throw new HttpsError("not-found", "This photo is no longer available.");
  }
  const post = snap.data();
  const base = `night_photos/${targetUid}/${startedAt}/${photoId}`;
  const copyTo = `reports/photos/${reportId}`;
  await copyForReview(bucket, `${base}_main.jpg`, `${copyTo}/main.jpg`);
  const insetCopy = post.inset_url ? `${copyTo}/inset.jpg` : null;
  if (insetCopy) {
    await copyForReview(bucket, `${base}_inset.jpg`, insetCopy);
  }
  return {
    started_at: startedAt,
    photo_id: photoId,
    taken_at: post.taken_at ?? null,
    drink_name: post.drink_name || null,
    drink_number: post.drink_number ?? null,
    bac: post.bac === undefined ? null : post.bac,
    main_copy: `${copyTo}/main.jpg`,
    inset_copy: insetCopy,
  };
}

/**
 * Whether a postNightPhoto request is the app's warm-up: it sends
 * `{warm: true}` when a night camera opens.
 * @param {object} data the request payload
 * @return {boolean}
 */
function isWarmUp(data) {
  return !!data && typeof data === "object" && data.warm === true;
}

/**
 * Gets this instance ready for the photo about to come. A cold instance
 * answered the first post of a session in about 4 s, a warm one in about 1 s
 * (measured 2026-12-01), and to the person who just tapped Post those seconds
 * look like a post that is stuck. Makes the first read a post makes, which
 * opens the Firestore channel, and loads the Vision client. Stores nothing,
 * counts as no attempt, and never fails: a warm-up that couldn't finish just
 * leaves the post to do the work itself.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the caller
 * @param {Function} params.warmSafeSearch loads the Vision client
 * @return {Promise<{warm: boolean}>}
 */
async function warmUp({db, uid, warmSafeSearch}) {
  await Promise.allSettled([
    db.doc(`public_profiles/${uid}`).get(),
    Promise.resolve().then(warmSafeSearch),
  ]);
  return {warm: true};
}

const MAX_TRACE_CHARS = 8000;

/**
 * The posting trace a warm-up may carry: the app's own record of what each
 * step of posting did (ids, states and times, never photo content), sent so
 * a post that looks stuck on one phone can be followed from the logs. A
 * string up to `MAX_TRACE_CHARS`, cut there; anything else is no trace.
 * @param {object} data the request payload
 * @return {?string}
 */
function traceOf(data) {
  if (!data || typeof data.trace !== "string" || data.trace.length === 0) {
    return null;
  }
  return data.trace.slice(0, MAX_TRACE_CHARS);
}

module.exports = {
  REPORT_COPY_TTL_MS, reportedPost, postReportId,
  isWarmUp, warmUp, traceOf, MAX_TRACE_CHARS,
  postNightPhoto, deleteNightPhoto, deletePhotosOfNight,
  deletePhotosOfDeletedNight, deletePhotosOfDeletedEndedCopy,
  deleteAllPhotos, sweepNightPhotos,
};
