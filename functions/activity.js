const {Timestamp} = require("firebase-admin/firestore");
const {hasInbox} = require("./push-text");

// Kept in step with REACTIONS in interactions.js (a test checks it). It is
// not required from there: interactions.js will require this module.
const REACTION_KEYS = ["beer", "water"];
// How long the bell keeps a row. A row about a photo expires with the photo's
// thread instead, until its night is over and the row is left without what was
// shared (retireItemsOfThread): what a cleanup misses never stays for a month.
const ROW_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const BATCH_SIZE = 400;
// Kinds an app from before the inbox doesn't know, so it shows no row of them.
const NEW_KINDS = ["night", "contact"];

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
 * The id of the row a person keeps of a friend request they accepted.
 * @param {string} uid the friend they accepted
 * @return {string} the row id
 */
function friendsItemId(uid) {
  return "f_" + uid;
}

/**
 * The id of the row announcing that a friend started a night.
 * @param {string} night the night's key, from nightKey
 * @return {string} the row id
 */
function nightItemId(night) {
  return "n_" + night;
}

/**
 * When a row written now expires.
 * @param {number} now epoch ms
 * @return {object} the row's expires_at
 */
function rowExpiry(now) {
  return Timestamp.fromMillis(now + ROW_TTL_MS);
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
 * @param {object} args.expiresAt when the photo's thread expires
 * @param {number} args.now epoch ms
 * @return {Promise<void>} resolves once written
 */
async function writeCommentItem({
  db, to, kind, from, fromName, commentId, text, photo, expiresAt, now,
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
    expires_at: rowExpiry(now),
    from,
    from_name: fromName,
  });
}

/**
 * Keeps, in the inbox of who accepted a friend request, that they are friends
 * now. Written opened: they just did it themselves, so it never counts.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.to who accepted
 * @param {string} args.from the new friend, who had asked
 * @param {string} args.fromName the new friend's username
 * @param {number} args.now epoch ms
 * @return {Promise<void>} resolves once written
 */
async function writeFriendsItem({db, to, from, fromName, now}) {
  await itemsRef(db, to).doc(friendsItemId(from)).set({
    kind: "friends",
    at: now,
    opened: true,
    expires_at: rowExpiry(now),
    from,
    from_name: fromName,
  });
}

/**
 * Tells someone that a person who has them in their contacts is on TrackSip.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.to the inbox's owner
 * @param {string} args.from who has their number
 * @param {string} args.fromName their username
 * @param {number} args.now epoch ms
 * @return {Promise<void>} resolves once written
 */
async function writeContactItem({db, to, from, fromName, now}) {
  await itemsRef(db, to).doc(`k_${from}`).set({
    kind: "contact",
    at: now,
    opened: false,
    expires_at: rowExpiry(now),
    from,
    from_name: fromName,
  });
}

/**
 * Tells someone that a friend started a night. `thread` is the night's key,
 * so the row goes with the night's thread when the night is hidden.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.to the inbox's owner
 * @param {string} args.from who started the night
 * @param {string} args.fromName their username
 * @param {string} args.night the night's key, from nightKey
 * @param {number} args.startedAt the night's start in ms
 * @param {number} args.now epoch ms
 * @return {Promise<void>} resolves once written
 */
async function writeNightItem({
  db, to, from, fromName, night, startedAt, now,
}) {
  await itemsRef(db, to).doc(nightItemId(night)).set({
    kind: "night",
    at: now,
    opened: false,
    expires_at: rowExpiry(now),
    from,
    from_name: fromName,
    thread: night,
    started_at: startedAt,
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
 * Takes what was shared off a thread's rows once its night has expired: the
 * photo, the comments and the reactions are deleted then, here too, and the
 * row stays, for ROW_TTL_MS, to say who did something. `people` is who the
 * row names besides `from`, so deleteActivityOf still finds them: the thread
 * that knew them is deleted next.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.thread the thread key
 * @return {Promise<void>} resolves once written
 */
async function retireItemsOfThread({db, thread}) {
  const found = await db.collectionGroup("items")
      .where("thread", "==", thread).get();
  for (let i = 0; i < found.docs.length; i += BATCH_SIZE) {
    const batch = db.batch();
    for (const doc of found.docs.slice(i, i + BATCH_SIZE)) {
      const {owner, reactors, at} = doc.data();
      const named = (reactors || []).map(({uid}) => uid);
      batch.update(doc.ref, {
        thumb_url: null, preview: null, retired: true,
        expires_at: rowExpiry(at),
        people: [...new Set([owner, ...named])],
        ...(reactors ? {
          emojis: {},
          reactors: reactors.map(({uid, username}) => ({uid, username})),
        } : {text: null}),
      });
    }
    await batch.commit();
  }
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
  await deleteMatching(db,
      db.collectionGroup("items").where("people", "array-contains", uid));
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
 * After a block or an unfriending: removes the rows two people caused in each
 * other's inbox, what anyone did on the other's photos included, and takes
 * each out of the other's reaction rows.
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
      const row = doc.data();
      if (!row.retired) {
        await rebuildReactionItem({db, thread: row.thread, without: y});
      } else if (row.reactors.some((reactor) => reactor.uid === y)) {
        // Its thread is gone, so there is nothing to recount it from.
        await doc.ref.delete();
      }
    }
  }
}

/**
 * The number on the bell: unopened rows and friend requests newer than the
 * last time the person looked.
 * @param {object} args the arguments
 * @param {object} args.db Firestore
 * @param {string} args.uid the person
 * @param {*} args.features what their phone's token registered: an app from
 *     before the inbox shows no row of a night that is over, nor NEW_KINDS
 * @return {Promise<?number>} the count, or null when counting fails
 */
async function activityBadge({db, uid, features}) {
  try {
    const inbox = await db.collection("activity").doc(uid).get();
    const seenAt = inbox.exists ? inbox.data().seen_at : null;
    const seen = seenAt ? seenAt.toMillis() : 0;
    const unseen = itemsRef(db, uid).where("opened", "==", false)
        .where("at", ">", seen);
    const [rows, requests] = await Promise.all([
      hasInbox(features) ?
        unseen.count().get().then((found) => found.data().count) :
        unseen.select("retired", "kind").get().then(({docs}) =>
          docs.map((doc) => doc.data()).filter((row) =>
            !row.retired && !NEW_KINDS.includes(row.kind)).length),
      db.collection("friend_requests").where("to", "==", uid)
          .where("created_at", ">", seen).count().get(),
    ]);
    return rows + requests.data().count;
  } catch (e) {
    console.error("activityBadge failed", e);
    return null;
  }
}

module.exports = {
  ROW_TTL_MS, REACTION_KEYS, itemsRef, reactionItemId, commentItemId,
  acceptedItemId, friendsItemId, nightItemId, photoOfThread, photoFields,
  writeCommentItem, writeAcceptedItem, writeFriendsItem, writeNightItem,
  writeContactItem,
  deleteItemsOfThread, retireItemsOfThread, deleteItemsOfComment,
  deleteActivityOf, activityBadge, hiddenFrom,
  rebuildReactionItem, deleteItemsBetween,
};
