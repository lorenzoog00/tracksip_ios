const {Timestamp} = require("firebase-admin/firestore");

// Kept in step with REACTIONS in interactions.js (a test checks it). It is
// not required from there: interactions.js will require this module.
const REACTION_KEYS = ["beer", "water"];
const ACCEPTED_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const BATCH_SIZE = 400;

/**
 * The inbox collection of a person.
 * @param {object} db Firestore
 * @param {string} uid the inbox's owner
 * @return {object} the collection activity/{uid}/items
 */
function itemsRef(db, uid) {
  return db.collection("activity").doc(uid).collection("items");
}

/**
 * The id of the row a photo's reactions share.
 * @param {string} thread the thread key
 * @return {string} the row id
 */
function reactionItemId(thread) {
  return "r_" + thread;
}

/**
 * The id of the row of one comment.
 * @param {string} commentId the comment id
 * @return {string} the row id
 */
function commentItemId(commentId) {
  return "c_" + commentId;
}

/**
 * The id of the row announcing that a friend accepted.
 * @param {string} uid the friend who accepted
 * @return {string} the row id
 */
function acceptedItemId(uid) {
  return "a_" + uid;
}

/**
 * Splits a photo thread's key into its parts.
 * @param {string} thread the thread key
 * @return {?object} {owner, startedAt, photoId}, or null for a night's key
 */
function photoOfThread(thread) {
  const parts = thread.split("_");
  if (parts.length !== 3) return null;
  return {owner: parts[0], startedAt: Number(parts[1]), photoId: parts[2]};
}

/**
 * The fields a row carries to show and open a photo.
 * @param {object} args the arguments
 * @param {string} args.thread the photo thread's key
 * @param {string} args.ownerName the photo owner's username
 * @param {object} args.post the photo's post doc data
 * @return {object} the photo fields of a row
 */
function photoFields({thread, ownerName, post}) {
  const {owner, startedAt, photoId} = photoOfThread(thread);
  return {
    thread,
    owner,
    owner_name: ownerName,
    started_at: startedAt,
    photo_id: photoId,
    thumb_url: post.main_feed_url || post.main_url || null,
    preview: post.preview || null,
  };
}

/**
 * Writes the row of a comment into someone's inbox.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.to the inbox's owner
 * @param {string} args.kind the row kind
 * @param {string} args.from who commented
 * @param {string} args.fromName the commenter's username
 * @param {string} args.commentId the comment id
 * @param {string} args.text the comment text
 * @param {object} args.photo the photo fields, from photoFields
 * @param {number} args.now epoch ms
 * @param {object} args.expiresAt when the row expires
 * @return {Promise<void>} resolves once written
 */
async function writeCommentItem({
  db, to, kind, from, fromName, commentId, text, photo, now, expiresAt,
}) {
  await itemsRef(db, to).doc(commentItemId(commentId)).set({
    kind,
    at: now,
    opened: false,
    expires_at: expiresAt,
    from,
    from_name: fromName,
    comment_id: commentId,
    text,
    ...photo,
  });
}

/**
 * Tells someone that a friend request of theirs was accepted.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.to the inbox's owner
 * @param {string} args.from who accepted
 * @param {string} args.fromName the accepter's username
 * @param {number} args.now epoch ms
 * @return {Promise<void>} resolves once written
 */
async function writeAcceptedItem({db, to, from, fromName, now}) {
  await itemsRef(db, to).doc(acceptedItemId(from)).set({
    kind: "accepted",
    at: now,
    opened: false,
    expires_at: Timestamp.fromMillis(now + ACCEPTED_TTL_MS),
    from,
    from_name: fromName,
  });
}

/**
 * Deletes the docs a query finds, in batches.
 * @param {object} db Firestore
 * @param {object} query the query
 * @return {Promise<void>} resolves once deleted
 */
async function deleteMatching(db, query) {
  const found = await query.get();
  for (let i = 0; i < found.docs.length; i += BATCH_SIZE) {
    const batch = db.batch();
    for (const doc of found.docs.slice(i, i + BATCH_SIZE)) {
      batch.delete(doc.ref);
    }
    await batch.commit();
  }
}

/**
 * Deletes a photo thread's rows from every inbox. Errors propagate.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.thread the thread key
 * @return {Promise<void>} resolves once deleted
 */
async function deleteItemsOfThread({db, thread}) {
  await deleteMatching(db,
      db.collectionGroup("items").where("thread", "==", thread));
}

/**
 * Deletes a comment's rows from every inbox. Errors propagate.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.commentId the comment id
 * @return {Promise<void>} resolves once deleted
 */
async function deleteItemsOfComment({db, commentId}) {
  await deleteMatching(db,
      db.collectionGroup("items").where("comment_id", "==", commentId));
}

/**
 * Deletes the accepted rows two people left in each other's inbox.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.a one friend
 * @param {string} args.b the other friend
 * @return {Promise<void>} resolves once deleted
 */
async function deleteAcceptedBetween({db, a, b}) {
  await Promise.all([
    itemsRef(db, a).doc(acceptedItemId(b)).delete(),
    itemsRef(db, b).doc(acceptedItemId(a)).delete(),
  ]);
}

/**
 * Deletes a person's inbox and every row they caused in others' inboxes.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.uid the deleted account
 * @return {Promise<void>} resolves once deleted
 */
async function deleteActivityOf({db, uid}) {
  await db.recursiveDelete(db.collection("activity").doc(uid));
  await deleteMatching(db,
      db.collectionGroup("items").where("from", "==", uid));
}

/**
 * Everyone whose reactions a person must not see: people they blocked and
 * people who blocked them.
 * @param {object} db Firestore
 * @param {string} uid the person
 * @return {Promise<Set<string>>} the hidden uids
 */
async function hiddenFrom(db, uid) {
  const [blocked, blockedBy] = await Promise.all([
    db.collection("blocks").doc(uid).collection("blocked").get(),
    db.collectionGroup("blocked").where("uid", "==", uid).get(),
  ]);
  return new Set([
    ...blocked.docs.map((doc) => doc.id),
    ...blockedBy.docs.map((doc) => doc.ref.parent.parent.id),
  ]);
}

/**
 * Rebuilds the owner's row of reactions for one photo from its thread. With
 * bump the row is (re)opened; without it an existing row is only renamed and
 * a missing one stays missing.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.thread the thread key
 * @param {number} args.now epoch ms
 * @param {?object} args.bump {ownerName, post, expiresAt}, or null
 * @param {?string} args.without a uid to leave out of the row even while
 *     their reaction doc still exists, or null
 * @return {Promise<void>} resolves once written
 */
async function rebuildReactionItem({
  db, thread, now, bump = null, without = null,
}) {
  const photo = photoOfThread(thread);
  if (!photo) return;
  const owner = photo.owner;
  const hidden = await hiddenFrom(db, owner);
  const rowRef = itemsRef(db, owner).doc(reactionItemId(thread));
  await db.runTransaction(async (tx) => {
    const [row, found] = await Promise.all([
      tx.get(rowRef),
      tx.get(db.collection("night_threads").doc(thread)
          .collection("reactions").orderBy("at", "desc").limit(500)),
    ]);
    const people = found.docs.map((doc) => doc.data()).filter((r) =>
      r.uid !== owner && r.uid !== without && !hidden.has(r.uid) &&
      REACTION_KEYS.includes(r.emoji));
    if (people.length === 0) {
      if (row.exists) tx.delete(rowRef);
      return;
    }
    if (!row.exists && !bump) return;
    const emojis = {};
    for (const {emoji} of people) emojis[emoji] = (emojis[emoji] || 0) + 1;
    const fields = {
      reactors: people.slice(0, 3).map(({uid, username, emoji}) =>
        ({uid, username, emoji})),
      count: people.length,
      emojis,
    };
    if (bump) {
      tx.set(rowRef, {
        kind: "reaction",
        at: now,
        opened: false,
        expires_at: bump.expiresAt,
        ...photoFields({thread, ownerName: bump.ownerName, post: bump.post}),
        ...fields,
      });
    } else {
      // update, not set with merge: merge would keep an emoji key that no
      // longer has a count inside emojis.
      tx.update(rowRef, fields);
    }
  });
}

/**
 * After a block: removes the rows two people caused in each other's inbox
 * and renames the reaction rows that counted the other one.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.a one person
 * @param {string} args.b the other person
 * @return {Promise<void>} resolves once cleaned
 */
async function deleteItemsBetween({db, a, b}) {
  for (const [x, y] of [[a, b], [b, a]]) {
    await deleteMatching(db, itemsRef(db, x).where("from", "==", y));
    await deleteMatching(db, itemsRef(db, x).where("owner", "==", y));
    const reactions = await itemsRef(db, x).where("kind", "==", "reaction")
        .get();
    for (const doc of reactions.docs) {
      await rebuildReactionItem({db, thread: doc.data().thread});
    }
  }
}

/**
 * The number on the bell: unopened rows and friend requests newer than the
 * last time the person looked.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.uid the person
 * @return {Promise<?number>} the count, or null when counting fails
 */
async function activityBadge({db, uid}) {
  try {
    const inbox = await db.collection("activity").doc(uid).get();
    const seenAt = inbox.exists ? inbox.data().seen_at : null;
    const seen = seenAt ? seenAt.toMillis() : 0;
    const [rows, requests] = await Promise.all([
      itemsRef(db, uid).where("opened", "==", false).where("at", ">", seen)
          .count().get(),
      db.collection("friend_requests").where("to", "==", uid)
          .where("created_at", ">", seen).count().get(),
    ]);
    return rows.data().count + requests.data().count;
  } catch (e) {
    console.error("activityBadge failed", e);
    return null;
  }
}

module.exports = {
  ACCEPTED_TTL_MS, REACTION_KEYS, itemsRef, reactionItemId, commentItemId,
  acceptedItemId, photoOfThread, photoFields, writeCommentItem,
  writeAcceptedItem, deleteItemsOfThread, deleteItemsOfComment,
  deleteAcceptedBetween, deleteActivityOf, activityBadge, hiddenFrom,
  rebuildReactionItem, deleteItemsBetween,
};
