const crypto = require("node:crypto");
const {HttpsError} = require("firebase-functions/v2/https");
const {FieldValue} = require("firebase-admin/firestore");

const MAX_BYTES = 512 * 1024;
const REJECTED = "That photo can't be used.";

/**
 * The public download URL for a stored avatar. Pure so it can be tested.
 * @param {{bucket: string, path: string, token: string, nowMs: number}} o
 * @return {string}
 */
function avatarUrl({bucket, path, token, nowMs}) {
  return `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/` +
    `${encodeURIComponent(path)}?alt=media&token=${token}&v=${nowMs}`;
}

/**
 * Decodes and sanity-checks the uploaded JPEG.
 * @param {*} value the base64 payload
 * @param {number} [maxBytes] the largest decoded size allowed
 * @param {string} [rejected] the copy when the bytes aren't a JPEG
 * @return {Buffer}
 */
function decodeJpeg(value, maxBytes = MAX_BYTES, rejected = REJECTED) {
  if (typeof value !== "string" || value === "") {
    throw new HttpsError("invalid-argument", "Missing photo.");
  }
  if (value.length > Math.ceil(maxBytes / 3) * 4) {
    throw new HttpsError("invalid-argument", "That photo is too large.");
  }
  const buffer = Buffer.from(value, "base64");
  if (buffer.length > maxBytes) {
    throw new HttpsError("invalid-argument", "That photo is too large.");
  }
  const isJpeg = buffer.length > 3 &&
    buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff;
  if (!isJpeg) throw new HttpsError("invalid-argument", rejected);
  return buffer;
}

// Likelihoods SafeSearch can return that count as a pass for that category.
const ADULT_OR_VIOLENCE_OK = ["VERY_UNLIKELY", "UNLIKELY", "POSSIBLE"];
const RACY_OK = [...ADULT_OR_VIOLENCE_OK, "LIKELY"];

// The code of the error verdictOf throws for an image Vision gave no verdict
// on (garbage bytes after a JPEG header, say): the image, not the service.
const BAD_IMAGE = "bad-image";

/**
 * The verdict in one Vision safeSearchDetection result. A per-image failure
 * comes back as result.error, not as a throw; it, or a missing annotation,
 * throws an error with code BAD_IMAGE. setAvatar fails closed on any throw;
 * a night photo treats this one as final.
 * @param {?object} result the first element of safeSearchDetection's reply
 * @return {{adult: string, violence: string, racy: string}}
 */
function verdictOf(result) {
  if (!result || result.error || !result.safeSearchAnnotation) {
    const reason = result && result.error ?
      result.error.message : "missing annotation";
    const error = new Error(`SafeSearch returned no verdict: ${reason}`);
    error.code = BAD_IMAGE;
    throw error;
  }
  const {adult, violence, racy} = result.safeSearchAnnotation;
  return {adult, violence, racy};
}

/**
 * Whether a SafeSearch verdict is too risky for a public avatar. Anything
 * missing or unrecognised (UNKNOWN, undefined) fails closed.
 * @param {?{adult: string, violence: string, racy: string}} verdict
 * @return {boolean}
 */
function isRejected(verdict) {
  const {adult, violence, racy} = verdict || {};
  return !ADULT_OR_VIOLENCE_OK.includes(adult) ||
    !ADULT_OR_VIOLENCE_OK.includes(violence) ||
    !RACY_OK.includes(racy);
}

/**
 * Sets or removes the caller's profile photo. Nothing is stored unless
 * SafeSearch passes; a SafeSearch outage fails closed.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {{name: string, file: Function}} params.bucket Cloud Storage bucket
 * @param {string} params.uid the caller
 * @param {{jpegBase64: ?string}} params.data the request payload
 * @param {Function} params.safeSearch (Buffer) => {adult, violence, racy}
 * @return {Promise<{photo_url: ?string}>}
 */
async function setAvatar({db, bucket, uid, data, safeSearch}) {
  const profileRef = db.doc(`public_profiles/${uid}`);
  const path = `avatars/${uid}.jpg`;
  const wantsRemoval = data && data.jpegBase64 === null;

  const buffer = wantsRemoval ? null : decodeJpeg(data && data.jpegBase64);
  const [profile, deleting] = await Promise.all([
    profileRef.get(),
    db.doc(`account_deletions/${uid}`).get(),
  ]);
  if (deleting.exists) {
    throw new HttpsError(
        "failed-precondition", "This account is being deleted.");
  }
  if (!profile.exists) {
    throw new HttpsError("failed-precondition", "Pick a username first.");
  }

  if (wantsRemoval) {
    await bucket.file(path).delete({ignoreNotFound: true});
    await profileRef.update({photo_url: FieldValue.delete()});
    return {photo_url: null};
  }

  let verdict;
  try {
    verdict = await safeSearch(buffer);
  } catch (error) {
    console.error("avatar safeSearch failed", error);
    throw new HttpsError(
        "unavailable", "Couldn't check that photo. Try again.");
  }
  if (isRejected(verdict)) throw new HttpsError("invalid-argument", REJECTED);

  const token = crypto.randomUUID();
  await bucket.file(path).save(buffer, {
    // Cloud Storage keeps custom metadata only under metadata.metadata; at the
    // top level the token is dropped and the tokenized URL answers 403.
    metadata: {
      contentType: "image/jpeg",
      metadata: {firebaseStorageDownloadTokens: token},
    },
  });
  const photoUrl = avatarUrl({
    bucket: bucket.name, path, token, nowMs: Date.now(),
  });
  await profileRef.update({photo_url: photoUrl});
  return {photo_url: photoUrl};
}

module.exports = {
  BAD_IMAGE, setAvatar, avatarUrl, isRejected, decodeJpeg, verdictOf,
};
