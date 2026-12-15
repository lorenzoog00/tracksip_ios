const {HttpsError} = require("firebase-functions/v2/https");
const {deleteThreadsFor, removeFromThread} = require("./interactions");
const {deleteAllPhotos} = require("./night-photos");
const {
  photoOfThread, rebuildReactionItem, deleteActivityOf,
} = require("./activity");

// eslint-disable-next-line require-jsdoc
async function deleteAccount({
  db,
  auth,
  bucket,
  uid,
  authTime,
  now = Date.now(),
}) {
  if (
    !Number.isFinite(authTime) ||
    now / 1000 - authTime > 300 ||
    authTime > now / 1000 + 60
  ) {
    throw new HttpsError(
        "unauthenticated",
        "Please sign in again before deleting your account.",
    );
  }
  // Block writes and late reports while old ID tokens remain valid.
  await db.doc(`account_deletions/${uid}`).set({startedAt: now});
  await db.recursiveDelete(db.doc(`users/${uid}`));
  await db.doc(`live_activities/${uid}`).delete();
  const owners = await db
      .collection("purchase_owners")
      .where("uid", "==", uid)
      .get();
  for (const owner of owners.docs) await owner.ref.delete();
  await deleteSocialData({db, bucket, uid});
  try {
    await auth.deleteUser(uid);
  } catch (error) {
    if (error.code !== "auth/user-not-found") throw error;
  }
  return {deleted: true};
}

// Friends data: profile, handle, graph (both directions), requests, blocks
// (both directions), shared night and its threads, reactions and comments on
// friends' nights, push token, notification prefs, night-start push mark,
// contact-push and contact-check bookkeeping, avatar file, and night photo
// posts and files.
// eslint-disable-next-line require-jsdoc
async function deleteSocialData({db, bucket, uid}) {
  // Found by owner, not via the profile: a retry after a partial failure has
  // no profile left to name the handle. Only handles owned by uid match.
  const handles = await db
      .collection("usernames")
      .where("uid", "==", uid)
      .get();
  for (const handle of handles.docs) await handle.ref.delete();

  const friends = await db.collection(`friendships/${uid}/friends`).get();
  for (const friend of friends.docs) {
    await db.doc(`friendships/${friend.id}/friends/${uid}`).delete();
  }
  await db.recursiveDelete(db.doc(`friendships/${uid}`));

  for (const field of ["from", "to"]) {
    const requests = await db
        .collection("friend_requests")
        .where(field, "==", uid)
        .get();
    for (const request of requests.docs) await request.ref.delete();
  }

  await db.recursiveDelete(db.doc(`blocks/${uid}`));
  const blockedBy = await db
      .collectionGroup("blocked")
      .where("uid", "==", uid)
      .get();
  for (const block of blockedBy.docs) await block.ref.delete();

  // With its ended copies (shared_nights/{uid}/ended/*).
  await db.recursiveDelete(db.doc(`shared_nights/${uid}`));
  // The shared_nights delete trigger removes only the current night's
  // thread, asynchronously and only if it runs; this removes every one.
  await deleteThreadsFor({db, uid});
  // What they left on other people's nights, summaries included: a deleted
  // account's name and words must not linger in a friend's feed card.
  const touched = new Map();
  for (const group of ["reactions", "comments"]) {
    const left = await db.collectionGroup(group).where("uid", "==", uid).get();
    for (const item of left.docs) {
      const threadRef = item.ref.parent.parent;
      touched.set(threadRef.path, threadRef);
    }
  }
  // A photo owner's row of reactions names them until it is rebuilt. It is
  // rebuilt without them first, while their reaction doc still marks the
  // thread as touched, so a failure leaves either that evidence (the retry
  // redoes the thread) or a row already clean. The rebuild after the removal
  // catches a friend's reaction that re-added the name in between. Errors
  // propagate, here and from deleteActivityOf.
  for (const threadRef of touched.values()) {
    const isPhoto = photoOfThread(threadRef.id) !== null;
    if (isPhoto) {
      await rebuildReactionItem({db, thread: threadRef.id, without: uid});
    }
    await removeFromThread({db, threadRef, uid});
    if (isPhoto) await rebuildReactionItem({db, thread: threadRef.id});
  }
  await deleteActivityOf({db, uid});
  await db.doc(`push_tokens/${uid}`).delete();
  await db.doc(`notification_prefs/${uid}`).delete();
  await db.doc(`night_start_pushes/${uid}`).delete();
  await db.doc(`contact_nudges/${uid}`).delete();
  await db.doc(`contact_match_limits/${uid}`).delete();
  await db.doc(`profile_stats/${uid}`).delete();
  await bucket.file(`avatars/${uid}.jpg`).delete({ignoreNotFound: true});
  await deleteAllPhotos({db, bucket, uid});
  // Last, so a failed earlier step leaves the profile for the retry.
  await db.doc(`public_profiles/${uid}`).delete();
}

module.exports = {deleteAccount};
