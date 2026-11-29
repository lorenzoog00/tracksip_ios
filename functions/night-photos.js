const crypto = require("node:crypto");
const {HttpsError} = require("firebase-functions/v2/https");
const {Timestamp} = require("firebase-admin/firestore");
const {decodeJpeg, isRejected, avatarUrl} = require("./avatar");
const {assertNotDeleting, isValidId} = require("./social");

const MAIN_MAX_BYTES = 1500000;
const INSET_MAX_BYTES = 512 * 1024;
const MAX_POSTS_PER_NIGHT = 50;
const MIN_GAP_MS = 5000;
const TAKEN_BEFORE_START_MS = 60 * 1000;
const TAKEN_AHEAD_MS = 5 * 60 * 1000;
const TTL_GRACE_MS = 48 * 60 * 60 * 1000;
const MAX_DRINK_NAME = 60;
const MAX_DRINK_ICON = 40;
const NOT_POSTABLE = "That photo can't be posted.";

/**
 * @param {string} message
 * @return {HttpsError}
 */
function invalid(message) {
  return new HttpsError("invalid-argument", message);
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
  const {startedAt, takenAt, drinkNumber, bac} = data;
  if (!Number.isFinite(startedAt)) throw invalid("Invalid night.");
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
    startedAt,
    takenAt,
    drinkNumber,
    bac: bacValue,
    drinkName: optionalText(data.drinkName, MAX_DRINK_NAME, "drink name"),
    drinkIcon: optionalText(data.drinkIcon, MAX_DRINK_ICON, "drink icon"),
  };
}

/**
 * Runs SafeSearch on one image; fails closed.
 * @param {Function} safeSearch
 * @param {Buffer} buffer
 * @return {Promise<void>}
 */
async function assertClean(safeSearch, buffer) {
  let verdict;
  try {
    verdict = await safeSearch(buffer);
  } catch (error) {
    console.error("night photo safeSearch failed", error);
    throw new HttpsError(
        "unavailable", "Couldn't check that photo. Try again.");
  }
  if (isRejected(verdict)) throw invalid(NOT_POSTABLE);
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
      metadata: {firebaseStorageDownloadTokens: token},
    },
  });
  return avatarUrl({bucket: bucket.name, path, token, nowMs: now});
}

/**
 * Posts a photo to the caller's live shared night. Nothing is stored unless
 * SafeSearch passes for every image; an outage fails closed.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the caller
 * @param {object} params.data the request payload
 * @param {Function} params.safeSearch (Buffer) => {adult, violence, racy}
 * @param {number} [params.now] ms
 * @return {Promise<object>} the post
 */
async function postNightPhoto({db, bucket, uid, data, safeSearch,
  now = Date.now()}) {
  const v = validateScalars(data || {}, now);

  const [deleting, profile, night] = await Promise.all([
    db.doc(`account_deletions/${uid}`).get(),
    db.doc(`public_profiles/${uid}`).get(),
    db.doc(`shared_nights/${uid}`).get(),
  ]);
  assertNotDeleting(deleting);
  if (!profile.exists) {
    throw new HttpsError("failed-precondition", "Pick a username first.");
  }
  const night_ = night.exists ? night.data() : null;
  const live = night_ && night_.started_at === v.startedAt &&
    (night_.ended_at === undefined || night_.ended_at === null) &&
    night_.expires_at && night_.expires_at.toMillis() > now;
  if (!live) {
    throw new HttpsError("failed-precondition", "Start a night to post.");
  }
  const expiresAt = Timestamp.fromMillis(
      night_.expires_at.toMillis() + TTL_GRACE_MS);

  const main = decodeJpeg(data.mainJpegBase64, MAIN_MAX_BYTES);
  const hasInset = data.insetJpegBase64 !== undefined &&
    data.insetJpegBase64 !== null;
  const inset = hasInset ?
    decodeJpeg(data.insetJpegBase64, INSET_MAX_BYTES) : null;
  await assertClean(safeSearch, main);
  if (inset) await assertClean(safeSearch, inset);

  const counterRef = db.doc(`night_photos/${uid}/nights/${v.startedAt}`);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(counterRef);
    const counter = snap.exists ? snap.data() : {};
    const count = counter.count || 0;
    if (count >= MAX_POSTS_PER_NIGHT) {
      throw new HttpsError(
          "resource-exhausted", "That's the photo limit for this night.");
    }
    if (counter.last_at && now - counter.last_at < MIN_GAP_MS) {
      throw new HttpsError("resource-exhausted", "Slow down a little.");
    }
    tx.set(counterRef, {
      count: count + 1, last_at: now, expires_at: expiresAt,
    });
  });

  const photoRef = db.collection(
      `night_photos/${uid}/nights/${v.startedAt}/photos`).doc();
  const base = `night_photos/${uid}/${v.startedAt}/${photoRef.id}`;
  const mainUrl = await saveJpeg(bucket, `${base}_main.jpg`, main, now);
  const insetUrl = inset ?
    await saveJpeg(bucket, `${base}_inset.jpg`, inset, now) : null;

  const doc = {
    taken_at: v.takenAt,
    main_url: mainUrl,
    drink_number: v.drinkNumber,
    expires_at: expiresAt,
  };
  if (insetUrl) doc.inset_url = insetUrl;
  if (v.drinkName !== null) doc.drink_name = v.drinkName;
  if (v.drinkIcon !== null) doc.drink_icon = v.drinkIcon;
  if (v.bac !== null) doc.bac = v.bac;
  await photoRef.set(doc);

  return {
    id: photoRef.id,
    started_at: v.startedAt,
    taken_at: v.takenAt,
    main_url: mainUrl,
    inset_url: insetUrl,
    drink_name: v.drinkName,
    drink_icon: v.drinkIcon,
    drink_number: v.drinkNumber,
    bac: v.bac,
  };
}

/**
 * Deletes one of the caller's night photos: the doc, both files and the
 * photo's comment thread. Idempotent. The post counter is not decremented.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.bucket Cloud Storage bucket
 * @param {string} params.uid the caller
 * @param {{startedAt: number, photoId: string}} params.data
 * @return {Promise<{status: string}>}
 */
async function deleteNightPhoto({db, bucket, uid, data}) {
  const {startedAt, photoId} = data || {};
  if (!Number.isFinite(startedAt)) throw invalid("Invalid night.");
  if (!isValidId(photoId)) throw invalid("Invalid photo.");

  await db.doc(`night_photos/${uid}/nights/${startedAt}/photos/${photoId}`)
      .delete();
  const base = `night_photos/${uid}/${startedAt}/${photoId}`;
  await bucket.file(`${base}_main.jpg`).delete({ignoreNotFound: true});
  await bucket.file(`${base}_inset.jpg`).delete({ignoreNotFound: true});
  await db.recursiveDelete(db.doc(`night_threads/${uid}_${startedAt}_${photoId}`));
  return {status: "deleted"};
}

module.exports = {postNightPhoto, deleteNightPhoto};
