const {HttpsError} = require("firebase-functions/v2/https");
const {Timestamp} = require("firebase-admin/firestore");
const {assertNotDeleting, isValidId} = require("./social");
const {tokenIsDead} = require("./live-activity");
const {pushAlert} = require("./push-text");
const {
  reactionItemId, commentItemId, photoFields, writeCommentItem,
  rebuildReactionItem, deleteItemsOfThread, deleteItemsOfComment,
  activityBadge,
} = require("./activity");

// ---------------------------------------------------------------------------
// Night reactions and comments
// ---------------------------------------------------------------------------

// A beer or a water: cheers, or "drink some water". Older keys (fire, laugh,
// woozy, heart) can still sit in a summary's counts; the app ignores them.
const REACTIONS = {
  beer: "🍻",
  water: "💧",
};
const REACTION_PUSH_GAP_MS = 15 * 60 * 1000;
const MAX_TRACKED_UIDS = 50;
const MAX_COMMENT_CHARS = 200;
const MAX_COMMENTS_PER_PERSON = 50;
const COMMENT_GAP_MS = 3000;
const LATEST_COMMENTS = 3;
const MAX_MENTION_LOOKUPS = 10;
// An @name starts the text or follows whitespace ("bob@carla" is no mention)
// and is a whole word of at most 20 characters (a longer one is no mention).
// A name may be followed by sentence punctuation: "@bobby." captures "bobby."
// (the trailing-dot retry in lookupHandle strips it), but a dot that goes on
// into more name characters means the word is longer than 20.
const MENTION_PATTERN =
  /(?:^|\s)@([a-z0-9._]{3,20})(?![a-z0-9_]|\.[a-z0-9._])/g;
const LINK_PATTERN = /https?:\/\/|www\./i;
// The doc under a night's limits/ that gates reaction pushes for all of the
// night's photos. The underscore keeps it apart from the per-person
// limits/{uid} docs: uids have none.
const PHOTO_REACTION_PUSHES = "photo_reactions";
// Thread docs outlive the night by this much. TTL only collects garbage:
// who may read a thread is decided from the shared night itself (rules and
// loadNight), whose expiry moves later with every drink.
const THREAD_GRACE_MS = 48 * 60 * 60 * 1000;

/**
 * The id of a night's thread: the owner and the night's start in ms.
 * Firebase uids contain no underscore, so the key splits unambiguously.
 * @param {string} owner the night owner's uid
 * @param {number} startedAt the shared night's start in ms
 * @return {string} the thread key
 */
function nightKey(owner, startedAt) {
  return `${owner}_${startedAt}`;
}

/**
 * The id of a thread: a night's own (owner and start) or, with a photoId, the
 * thread of one photo posted in that night.
 * @param {string} owner the night owner's uid
 * @param {number} startedAt the shared night's start in ms
 * @param {?string} [photoId] the photo's id, absent for the night's thread
 * @return {string} the thread key
 */
function threadKey(owner, startedAt, photoId) {
  if (photoId == null) return nightKey(owner, startedAt);
  return `${owner}_${startedAt}_${photoId}`;
}

/**
 * The night's own thread doc. Every thread of the night, its photos'
 * included, keeps per-person limits (limits/{uid}) here, so they count per
 * night; it need not exist itself.
 * @param {object} db Firestore
 * @param {string} owner the night owner's uid
 * @param {number} startedAt the shared night's start in ms
 * @return {object} the night_threads document reference
 */
function nightThreadRef(db, owner, startedAt) {
  return db.doc(`night_threads/${nightKey(owner, startedAt)}`);
}

/**
 * The path of the night's own thread for a photo thread's path, or null for
 * a night's own thread. Uids and photo ids contain no underscore.
 * @param {string} path a night_threads document path
 * @return {?string} the night's thread path
 */
function nightOfPhotoThread(path) {
  const key = path.split("/").pop().split("_");
  return key.length === 3 ? `night_threads/${key[0]}_${key[1]}` : null;
}

/**
 * Reads the optional photoId of a request: null when absent, otherwise it
 * must be a valid id.
 * @param {object} data the request payload
 * @return {?string} the photo id or null
 */
function photoIdOf(data) {
  const photoId = data && data.photoId;
  if (photoId == null) return null;
  if (!isValidId(photoId)) {
    throw new HttpsError("invalid-argument", "That photo isn't valid.");
  }
  return photoId;
}

/**
 * Throws unless the photo post exists. Called after loadNight, so the caller
 * is already known to see the night.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.owner the night owner's uid
 * @param {number} params.startedAt the night's start in ms
 * @param {?string} params.photoId the photo's id; nothing is checked if null
 * @return {Promise<?object>} the photo post's data, or null for no photo
 */
async function requirePhoto({db, owner, startedAt, photoId}) {
  if (photoId === null) return null;
  const photo = await db
      .doc(`night_photos/${owner}/nights/${startedAt}/photos/${photoId}`).get();
  if (!photo.exists) {
    throw new HttpsError("not-found", "This photo is no longer available.");
  }
  return photo.data();
}

/**
 * The thread doc fields that say which night (and photo) a thread is on.
 * @param {string} owner the night owner's uid
 * @param {number} startedAt the night's start in ms
 * @param {?string} photoId the photo's id or null
 * @return {object} owner, started_at and, for a photo thread, photo_id
 */
function threadIdentity(owner, startedAt, photoId) {
  return photoId === null ?
    {owner, started_at: startedAt} :
    {owner, started_at: startedAt, photo_id: photoId};
}

/**
 * The unexpired data of one night: the main shared_nights doc while it is
 * still that night, otherwise the ended copy the owner's app wrote under
 * shared_nights/{owner}/ended/{startedAt} (the main doc has moved on to a
 * newer night). The same test the rules' nightVisible() makes.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.owner the night owner's uid
 * @param {number} params.startedAt the night's start in ms
 * @param {number} params.now current time in ms
 * @param {Function} [params.read] (ref) => snapshot; a transaction's get to
 *     read inside it, plain reads by default
 * @return {Promise<object|null>} the night data, or null if not visible
 */
async function visibleNight({db, owner, startedAt, now,
  read = (ref) => ref.get()}) {
  const unexpired = (data) => {
    const expiresAt = data && data.expires_at && data.expires_at.toMillis();
    return expiresAt > now;
  };
  const main = await read(db.doc(`shared_nights/${owner}`));
  const night = main.exists ? main.data() : null;
  if (night && night.started_at === startedAt && unexpired(night)) {
    return night;
  }
  const ended = await read(db.doc(`shared_nights/${owner}/ended/${startedAt}`));
  const copy = ended.exists ? ended.data() : null;
  return copy && unexpired(copy) ? copy : null;
}

/**
 * Loads the shared night a caller wants to interact with and checks they may.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.owner the night owner's uid
 * @param {number} params.startedAt the night's start in ms
 * @param {string} params.uid the caller
 * @param {number} params.now current time in ms
 * @return {Promise<{night: object, ownerName: string, viewerName: string}>}
 *     the shared night data and both usernames
 */
async function loadNight({db, owner, startedAt, uid, now}) {
  const night = await visibleNight({db, owner, startedAt, now});
  if (!night) {
    throw new HttpsError("not-found", "This night is no longer available.");
  }

  if (uid !== owner) {
    const [friend, blockedOwner, blockedViewer] = await Promise.all([
      db.doc(`friendships/${owner}/friends/${uid}`).get(),
      db.doc(`blocks/${uid}/blocked/${owner}`).get(),
      db.doc(`blocks/${owner}/blocked/${uid}`).get(),
    ]);
    if (!friend.exists || blockedOwner.exists || blockedViewer.exists) {
      throw new HttpsError("permission-denied", "You can't see this night.");
    }
  }

  const [viewerProfile, ownerProfile] = await Promise.all([
    db.doc(`public_profiles/${uid}`).get(),
    db.doc(`public_profiles/${owner}`).get(),
  ]);
  if (!viewerProfile.exists) {
    throw new HttpsError("failed-precondition", "Pick a username first.");
  }
  return {
    night,
    ownerName: ownerProfile.exists ? ownerProfile.data().username : "",
    viewerName: viewerProfile.data().username,
  };
}

/**
 * When a thread doc written now may be deleted by TTL: 48 h after the night
 * currently expires. The night's expiry only moves later, so every doc of a
 * thread outlives the night it belongs to.
 * @param {object} night the shared night data
 * @return {Timestamp} the doc's expires_at
 */
function threadExpiry(night) {
  return Timestamp.fromMillis(night.expires_at.toMillis() + THREAD_GRACE_MS);
}

/**
 * Keeps the newest entries of a list, dropping the oldest.
 * @param {string[]} list uids, newest last
 * @return {string[]} at most MAX_TRACKED_UIDS entries
 */
function capped(list) {
  return list.slice(-MAX_TRACKED_UIDS);
}

/**
 * Sends a push, swallowing failures: the reaction or comment is already
 * committed and is the source of truth.
 * @param {Function} notify injected notifier
 * @param {string} kind the push kind
 * @param {string} toUid recipient
 * @param {object} payload the push payload
 */
async function notifySafely(notify, kind, toUid, payload) {
  try {
    await notify(toUid, kind, payload);
  } catch (error) {
    console.error(`notify ${kind} failed`, error);
  }
}

/**
 * Sets, changes or removes the caller's single reaction on a friend's night.
 * A reaction sets it (sending the one already held changes nothing); null
 * removes it. The app sends the state it wants, never a toggle, so a
 * repeated or out-of-order call can't flip the result.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the caller
 * @param {{owner: string, startedAt: number, photoId: ?string,
 *     emoji: ?string}} params.data the request payload; emoji is a
 *     REACTIONS key or null, photoId picks a photo's thread
 * @param {Function} params.notify (toUid, kind, payload) => Promise
 * @param {number} [params.now] current time in ms
 * @return {Promise<{emoji: ?string}>} the caller's reaction afterwards
 */
async function reactToNight({db, uid, data, notify, now = Date.now()}) {
  const {owner, startedAt, emoji} = data || {};
  if (!isValidId(owner) || !Number.isFinite(startedAt)) {
    throw new HttpsError("invalid-argument", "That night isn't valid.");
  }
  if (emoji != null && !Object.hasOwn(REACTIONS, emoji)) {
    throw new HttpsError("invalid-argument", "That reaction isn't allowed.");
  }
  const photoId = photoIdOf(data);
  const {night, ownerName, viewerName} =
      await loadNight({db, owner, startedAt, uid, now});
  const post = await requirePhoto({db, owner, startedAt, photoId});

  const threadRef =
      db.doc(`night_threads/${threadKey(owner, startedAt, photoId)}`);
  const reactionRef = threadRef.collection("reactions").doc(uid);
  // A photo's reaction pushes are gated per night, not per photo: one push
  // per reactor per night, REACTION_PUSH_GAP_MS apart, across the night's
  // photos. The night's own thread keeps its own gate in its summary.
  const gateRef = photoId === null ? null :
    nightThreadRef(db, owner, startedAt)
        .collection("limits").doc(PHOTO_REACTION_PUSHES);
  const outcome = await db.runTransaction(async (tx) => {
    const [deleting, thread, existing, gateSnap] = await Promise.all([
      tx.get(db.doc(`account_deletions/${uid}`)),
      tx.get(threadRef),
      tx.get(reactionRef),
      gateRef === null ? null : tx.get(gateRef),
    ]);
    assertNotDeleting(deleting);

    const previous = existing.exists ? existing.data().emoji : null;
    const next = emoji == null ? null : emoji;
    if (next === previous) {
      return {emoji: next, others: null, changed: false};
    }
    const summary = thread.exists ? thread.data() : {};
    const counts = {...(summary.reactions || {})};
    if (previous) counts[previous] = Math.max(0, (counts[previous] || 0) - 1);
    if (next) counts[next] = (counts[next] || 0) + 1;

    let reactors = (summary.reactors || []).filter((id) => id !== uid);
    if (next) reactors = capped([...reactors, uid]);

    // The owner may react to their own night, but never pushes themselves and
    // never counts as one of the "others" in a grouped push. The waiting
    // list stays on the thread, so "others" counts this photo's reactors.
    const isOwner = uid === owner;
    const gate = gateRef === null ? summary :
      gateSnap.exists ? gateSnap.data() : {};
    const pushed = gate.pushed_reactors || [];
    const lastPush = gate.last_reaction_push_at;
    const mayPush = !isOwner && next !== null && !pushed.includes(uid) &&
        (typeof lastPush !== "number" || now - lastPush >= REACTION_PUSH_GAP_MS);
    let waiting = (summary.unpushed_reactors || []).filter((id) => id !== uid);
    const update = {};
    let others = null;
    if (mayPush) {
      others = waiting.length;
      waiting = [];
      update.last_reaction_push_at = now;
      update.pushed_reactors = capped([...pushed, uid]);
    } else if (!isOwner && next !== null && !pushed.includes(uid)) {
      waiting = capped([...waiting, uid]);
    }

    tx.set(threadRef, {
      ...threadIdentity(owner, startedAt, photoId),
      expires_at: threadExpiry(night),
      reactions: counts,
      reactors,
      unpushed_reactors: waiting,
      comment_count: summary.comment_count || 0,
      latest_comments: summary.latest_comments || [],
      ...(gateRef === null ? update : {}),
    }, {merge: true});
    if (gateRef !== null && mayPush) {
      tx.set(gateRef, {...update, expires_at: threadExpiry(night)});
    }
    if (next) {
      tx.set(reactionRef, {
        uid,
        username: viewerName,
        emoji: next,
        at: now,
        expires_at: threadExpiry(night),
      });
    } else {
      tx.delete(reactionRef);
    }
    return {emoji: next, others, changed: true};
  });

  const thread = threadKey(owner, startedAt, photoId);
  if (outcome.changed && photoId !== null && uid !== owner) {
    try {
      await rebuildReactionItem({db, thread, now,
        bump: outcome.emoji === null ? null :
          {ownerName, post, expiresAt: threadExpiry(night)}});
    } catch (error) {
      console.error("reaction row failed", error);
    }
  }
  if (outcome.others !== null) {
    await notifySafely(notify, "reaction", owner, {
      from: viewerName,
      owner,
      ownerName,
      startedAt,
      ...(photoId === null ? {} : {photoId}),
      emoji: REACTIONS[outcome.emoji],
      others: outcome.others,
      ...(photoId === null ? {} : {item: reactionItemId(thread)}),
    });
  }
  return {emoji: outcome.emoji};
}

/**
 * Validates the night reference every comment call carries.
 * @param {object} data the request payload
 * @return {{owner: string, startedAt: number, photoId: ?string}} the
 *     validated reference; photoId is null for the night's own thread
 */
function nightRef(data) {
  const {owner, startedAt} = data || {};
  if (!isValidId(owner) || !Number.isFinite(startedAt)) {
    throw new HttpsError("invalid-argument", "That night isn't valid.");
  }
  return {owner, startedAt, photoId: photoIdOf(data)};
}

/**
 * Checks and normalises comment text.
 * @param {*} raw the submitted text
 * @return {string} the trimmed text
 */
function cleanCommentText(raw) {
  const text = typeof raw === "string" ? raw.trim() : "";
  if (text === "") {
    throw new HttpsError("invalid-argument", "Write a comment first.");
  }
  if (Array.from(text).length > MAX_COMMENT_CHARS) {
    throw new HttpsError("invalid-argument",
        "Comments are 200 characters at most.");
  }
  if (LINK_PATTERN.test(text)) {
    throw new HttpsError("invalid-argument",
        "Links aren't allowed in comments.");
  }
  return text;
}

/**
 * Whether either of two people has blocked the other.
 * @param {object} db Firestore
 * @param {string} a one uid
 * @param {string} b the other uid
 * @return {Promise<boolean>} true when a block exists in either direction
 */
async function blockedEitherWay(db, a, b) {
  const [ab, ba] = await Promise.all([
    db.doc(`blocks/${a}/blocked/${b}`).get(),
    db.doc(`blocks/${b}/blocked/${a}`).get(),
  ]);
  return ab.exists || ba.exists;
}

/**
 * Whether a person may still see a night: its owner or a current friend.
 * @param {object} db Firestore
 * @param {string} owner the night owner's uid
 * @param {string} uid the person
 * @return {Promise<boolean>} true when they are the owner or a friend
 */
async function isOwnerOrFriend(db, owner, uid) {
  if (uid === owner) return true;
  return (await db.doc(`friendships/${owner}/friends/${uid}`).get()).exists;
}

/**
 * Finds the account behind a written @name. "thanks @bobby." captures
 * "bobby.", so a name that doesn't exist is tried again without trailing
 * dots and underscores, as the app does when it highlights mentions.
 * @param {object} db Firestore
 * @param {string} name the lowercased name after the @
 * @return {Promise<?{uid: string, username: string}>} the account, or null
 */
async function lookupHandle(db, name) {
  const exact = await db.doc(`usernames/${name}`).get();
  if (exact.exists) return {uid: exact.data().uid, username: name};
  const trimmed = name.replace(/[._]+$/, "");
  if (trimmed === name || trimmed.length < 3) return null;
  const again = await db.doc(`usernames/${trimmed}`).get();
  return again.exists ? {uid: again.data().uid, username: trimmed} : null;
}

/**
 * Resolves @usernames in a comment to people who can see the night. The
 * author, strangers, non-friends of the owner and blocked people are dropped.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.text the comment text
 * @param {string} params.owner the night owner's uid
 * @param {string} params.author the author's uid
 * @return {Promise<Array<{uid: string, username: string}>>} deduped mentions
 */
async function resolveMentions({db, text, owner, author}) {
  const names = [...new Set(
      [...text.toLowerCase().matchAll(MENTION_PATTERN)]
          .map((match) => match[1]))].slice(0, MAX_MENTION_LOOKUPS);
  const resolved = await Promise.all(names.map(async (name) => {
    const handle = await lookupHandle(db, name);
    if (!handle) return null;
    const {uid, username} = handle;
    if (uid === author) return null;
    const [visible, blocked] = await Promise.all([
      isOwnerOrFriend(db, owner, uid),
      blockedEitherWay(db, author, uid),
    ]);
    return visible && !blocked ? {uid, username} : null;
  }));
  const seen = new Set();
  return resolved.filter((mention) => {
    if (!mention || seen.has(mention.uid)) return false;
    seen.add(mention.uid);
    return true;
  });
}

/**
 * Adds a comment to a friend's night, updating the thread summary and
 * pushing the owner, earlier commenters and anyone mentioned.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the caller
 * @param {{owner: string, startedAt: number, text: string}} params.data
 *     the request payload
 * @param {Function} params.notify (toUid, kind, payload) => Promise
 * @param {number} [params.now] current time in ms
 * @return {Promise<{id: string, text: string, mentions: Array, at: number}>}
 *     the stored comment
 */
async function addComment({db, uid, data, notify, now = Date.now()}) {
  const {owner, startedAt, photoId} = nightRef(data);
  const text = cleanCommentText(data.text);
  const {night, ownerName, viewerName} =
      await loadNight({db, owner, startedAt, uid, now});
  const post = await requirePhoto({db, owner, startedAt, photoId});
  const mentions = await resolveMentions({db, text, owner, author: uid});

  const threadRef =
      db.doc(`night_threads/${threadKey(owner, startedAt, photoId)}`);
  // One limit per person per night, across the night's own thread and its
  // photos' threads.
  const limitRef =
      nightThreadRef(db, owner, startedAt).collection("limits").doc(uid);
  const commentRef = threadRef.collection("comments").doc();
  const earlier = await db.runTransaction(async (tx) => {
    const [deleting, thread, limit, before] = await Promise.all([
      tx.get(db.doc(`account_deletions/${uid}`)),
      tx.get(threadRef),
      tx.get(limitRef),
      tx.get(threadRef.collection("comments").orderBy("at").select("uid")),
    ]);
    assertNotDeleting(deleting);

    const used = limit.exists ? limit.data() : {count: 0, last_at: null};
    if (used.count >= MAX_COMMENTS_PER_PERSON) {
      throw new HttpsError("resource-exhausted",
          "That's the comment limit for this night.");
    }
    if (typeof used.last_at === "number" &&
        now - used.last_at < COMMENT_GAP_MS) {
      throw new HttpsError("resource-exhausted", "Slow down a little.");
    }

    const summary = thread.exists ? thread.data() : {};
    const latest = [...(summary.latest_comments || []),
      {id: commentRef.id, uid, username: viewerName, text, at: now}]
        .slice(-LATEST_COMMENTS);
    const fresh = thread.exists ? {} : {
      reactions: {}, reactors: [], unpushed_reactors: [],
    };
    tx.set(threadRef, {
      ...threadIdentity(owner, startedAt, photoId),
      expires_at: threadExpiry(night),
      ...fresh,
      comment_count: (summary.comment_count || 0) + 1,
      latest_comments: latest,
    }, {merge: true});
    tx.set(limitRef, {
      count: used.count + 1,
      last_at: now,
      expires_at: threadExpiry(night),
    });
    tx.set(commentRef, {
      uid,
      username: viewerName,
      text,
      mentions,
      at: now,
      expires_at: threadExpiry(night),
    });
    return [...new Set(before.docs.map((doc) => doc.data().uid))];
  });

  await pushComment({
    db, notify, owner, ownerName, startedAt, photoId, uid, viewerName, text,
    mentions, earlier, commentId: commentRef.id, post, night, now,
  });
  return {id: commentRef.id, text, mentions, at: now};
}

/**
 * Pushes the people a new comment concerns: mentioned viewers get a
 * mention, otherwise the owner gets a comment and earlier commenters a
 * reply. Nobody gets two pushes and the author gets none. Anyone who can no
 * longer see the night or who is blocked either way with the author is
 * skipped.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {Function} params.notify injected notifier
 * @param {string} params.owner the night owner's uid
 * @param {string} params.ownerName the owner's username
 * @param {number} params.startedAt the night's start in ms
 * @param {?string} params.photoId the photo's id, null for a night thread
 * @param {string} params.uid the author
 * @param {string} params.viewerName the author's username
 * @param {string} params.text the comment text
 * @param {Array<{uid: string}>} params.mentions the resolved mentions
 * @param {string[]} params.earlier uids of earlier commenters, oldest first
 * @param {string} params.commentId the new comment's id
 * @param {?object} params.post the photo post's data, null for a night thread
 * @param {object} params.night the shared night data
 * @param {number} params.now current time in ms
 */
async function pushComment({db, notify, owner, ownerName, startedAt, photoId,
  uid, viewerName, text, mentions, earlier, commentId, post, night, now}) {
  const kinds = new Map();
  if (uid !== owner) kinds.set(owner, "comment");
  for (const id of earlier) if (!kinds.has(id)) kinds.set(id, "reply");
  for (const {uid: id} of mentions) {
    if (id !== owner) kinds.set(id, "mention");
  }
  kinds.delete(uid);

  const thread = threadKey(owner, startedAt, photoId);
  const itemPayload = {
    from: viewerName, owner, ownerName, startedAt, text,
    ...(photoId === null ? {} : {
      photoId, commentId, item: commentItemId(commentId),
    }),
  };
  await Promise.all([...kinds].map(async ([toUid, kind]) => {
    try {
      const [visible, blocked] = await Promise.all([
        isOwnerOrFriend(db, owner, toUid),
        blockedEitherWay(db, uid, toUid),
      ]);
      if (!visible || blocked) return;
    } catch (error) {
      console.error("comment push check failed", error);
      return;
    }
    // The row goes in before the push, so the push's badge counts it.
    if (photoId !== null) {
      try {
        await writeCommentItem({
          db, to: toUid, kind, from: uid, fromName: viewerName, commentId,
          text, now, expiresAt: threadExpiry(night),
          photo: photoFields({thread, ownerName, post}),
        });
      } catch (error) {
        console.error("comment row failed", error);
      }
    }
    await notifySafely(notify, kind, toUid, itemPayload);
  }));
}

/**
 * Deletes a comment. Its author and the night's owner may.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the caller
 * @param {{owner: string, startedAt: number, commentId: string}} params.data
 *     the request payload
 * @param {number} [params.now] current time in ms
 * @return {Promise<{status: string}>} "deleted"
 */
async function deleteComment({db, uid, data, now = Date.now()}) {
  const {owner, startedAt, photoId} = nightRef(data);
  const commentId = data.commentId;
  if (!isValidId(commentId)) {
    throw new HttpsError("invalid-argument", "That comment isn't valid.");
  }
  await loadNight({db, owner, startedAt, uid, now});
  await requirePhoto({db, owner, startedAt, photoId});

  const threadRef =
      db.doc(`night_threads/${threadKey(owner, startedAt, photoId)}`);
  const commentRef = threadRef.collection("comments").doc(commentId);
  await db.runTransaction(async (tx) => {
    const [deleting, thread, existing, newest] = await Promise.all([
      tx.get(db.doc(`account_deletions/${uid}`)),
      tx.get(threadRef),
      tx.get(commentRef),
      tx.get(threadRef.collection("comments")
          .orderBy("at", "desc").limit(LATEST_COMMENTS + 1)),
    ]);
    assertNotDeleting(deleting);
    if (!existing.exists) {
      throw new HttpsError("not-found", "That comment is already gone.");
    }
    if (existing.data().uid !== uid && uid !== owner) {
      throw new HttpsError("permission-denied",
          "You can't delete this comment.");
    }
    const summary = thread.exists ? thread.data() : {};
    tx.delete(commentRef);
    tx.set(threadRef, {
      comment_count: Math.max(0, (summary.comment_count || 0) - 1),
      latest_comments: latestComments(newest.docs,
          (doc) => doc.id !== commentId),
    }, {merge: true});
  });
  if (photoId !== null) {
    try {
      await deleteItemsOfComment({db, commentId});
    } catch (error) {
      console.error("comment rows cleanup failed", error);
    }
  }
  return {status: "deleted"};
}

/**
 * Rebuilds a summary's latest_comments from the newest comments.
 * @param {object[]} newestDocs comment snapshots, newest first
 * @param {Function} keep (doc) => boolean, false for comments going away
 * @return {Array<object>} the last LATEST_COMMENTS kept, oldest first
 */
function latestComments(newestDocs, keep) {
  return newestDocs
      .filter(keep)
      .slice(0, LATEST_COMMENTS)
      .reverse()
      .map((doc) => {
        const {uid: author, username, text, at} = doc.data();
        return {id: doc.id, uid: author, username, text, at};
      });
}

/**
 * Removes everything one person left on someone else's night: their
 * reaction, comments and rate limit, and every trace of them in the
 * summary (counts, reactor lists, latest comments). Used by account
 * deletion.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {object} params.threadRef the night_threads document
 * @param {string} params.uid the person being removed
 */
async function removeFromThread({db, threadRef, uid}) {
  const reactionRef = threadRef.collection("reactions").doc(uid);
  const limitRef = threadRef.collection("limits").doc(uid);
  const comments = threadRef.collection("comments");
  // A photo thread's limit and reaction push gate live on its night.
  const night = nightOfPhotoThread(threadRef.path);
  const nightLimitRef = night === null ? null :
    db.doc(`${night}/limits/${uid}`);
  const gateRef = night === null ? null :
    db.doc(`${night}/limits/${PHOTO_REACTION_PUSHES}`);
  const without = (list) => (list || []).filter((id) => id !== uid);
  await db.runTransaction(async (tx) => {
    // One person has at most MAX_COMMENTS_PER_PERSON comments, so this many
    // newest comments always holds the newest LATEST_COMMENTS of others.
    const [thread, reaction, mine, newest, gate] = await Promise.all([
      tx.get(threadRef),
      tx.get(reactionRef),
      tx.get(comments.where("uid", "==", uid)),
      tx.get(comments.orderBy("at", "desc")
          .limit(LATEST_COMMENTS + MAX_COMMENTS_PER_PERSON)),
      gateRef === null ? null : tx.get(gateRef),
    ]);
    if (reaction.exists) tx.delete(reactionRef);
    for (const doc of mine.docs) tx.delete(doc.ref);
    tx.delete(limitRef);
    if (nightLimitRef !== null) tx.delete(nightLimitRef);
    if (gate && gate.exists) {
      tx.set(gateRef, {pushed_reactors: without(gate.data().pushed_reactors)},
          {merge: true});
    }
    if (!thread.exists) return;

    const summary = thread.data();
    const counts = {...(summary.reactions || {})};
    const emoji = reaction.exists ? reaction.data().emoji : null;
    if (emoji) counts[emoji] = Math.max(0, (counts[emoji] || 0) - 1);
    tx.set(threadRef, {
      reactions: counts,
      reactors: without(summary.reactors),
      pushed_reactors: without(summary.pushed_reactors),
      unpushed_reactors: without(summary.unpushed_reactors),
      comment_count: Math.max(0, (summary.comment_count || 0) - mine.size),
      latest_comments: latestComments(newest.docs,
          (doc) => doc.data().uid !== uid),
    }, {merge: true});
  });
}

/**
 * Reads a night's reactions and comments, oldest first, leaving out anyone
 * the caller has blocked or who has blocked the caller.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the caller
 * @param {{owner: string, startedAt: number}} params.data the request payload
 * @param {number} [params.now] current time in ms
 * @return {Promise<{reactions: Array, comments: Array}>} the visible thread
 */
async function getNightThread({db, uid, data, now = Date.now()}) {
  const {owner, startedAt, photoId} = nightRef(data);
  await loadNight({db, owner, startedAt, uid, now});
  await requirePhoto({db, owner, startedAt, photoId});

  const threadRef =
      db.doc(`night_threads/${threadKey(owner, startedAt, photoId)}`);
  const [reactionDocs, commentDocs] = await Promise.all([
    threadRef.collection("reactions").orderBy("at").limit(500).get(),
    threadRef.collection("comments").orderBy("at").limit(500).get(),
  ]);
  const authors = new Set([...reactionDocs.docs, ...commentDocs.docs]
      .map((doc) => doc.data().uid));
  authors.delete(uid);
  const hidden = new Set();
  await Promise.all([...authors].map(async (author) => {
    if (await blockedEitherWay(db, uid, author)) hidden.add(author);
  }));

  return {
    reactions: reactionDocs.docs
        .filter((doc) => !hidden.has(doc.data().uid))
        .map((doc) => {
          const {uid: id, username, emoji, at} = doc.data();
          return {uid: id, username, emoji, at};
        }),
    comments: commentDocs.docs
        .filter((doc) => !hidden.has(doc.data().uid))
        .map((doc) => {
          const {uid: id, username, text, mentions, at} = doc.data();
          return {id: doc.id, uid: id, username, text, mentions, at};
        }),
  };
}

// ---------------------------------------------------------------------------
// Thread pushes and cleanup
// ---------------------------------------------------------------------------

const MAX_PUSH_TEXT_CHARS = 80;

/**
 * Cuts comment text for a push body: 80 characters at most, the last one
 * an ellipsis when anything was cut.
 * @param {string} text the comment text
 * @return {string} the text as shown in the push
 */
function pushText(text) {
  const chars = Array.from(text);
  if (chars.length <= MAX_PUSH_TEXT_CHARS) return text;
  return `${chars.slice(0, MAX_PUSH_TEXT_CHARS - 1).join("").trimEnd()}…`;
}

// The notification_prefs switch each kind obeys. Mentions ride on replies.
const THREAD_PREF = {
  reaction: "reactions",
  comment: "comments",
  reply: "replies",
  mention: "replies",
};
const THREAD_COPY = {
  reaction: ({from, emoji, others}) => {
    if (!(others > 0)) return `@${from} reacted ${emoji} to your night`;
    const people = others === 1 ? "1 other" : `${others} others`;
    return `@${from} and ${people} reacted to your night`;
  },
  comment: ({from, text}) => `@${from} commented: ${pushText(text)}`,
  reply: ({from, ownerName, text}) => from === ownerName ?
    `@${from} replied on their night: ${pushText(text)}` :
    `@${from} on @${ownerName}'s night: ${pushText(text)}`,
  mention: ({from, ownerName, text}) =>
    `@${from} mentioned you on @${ownerName}'s night: ${pushText(text)}`,
};
// The same kinds for a push about one photo (payload.photoId is set).
const PHOTO_THREAD_COPY = {
  reaction: ({from, emoji, others}) => {
    if (!(others > 0)) return `@${from} reacted ${emoji} to your photo`;
    const people = others === 1 ? "1 other" : `${others} others`;
    return `@${from} and ${people} reacted to your photo`;
  },
  comment: ({from, text}) =>
    `@${from} commented on your photo: ${pushText(text)}`,
  reply: ({from, ownerName, text}) => from === ownerName ?
    `@${from} replied on their photo: ${pushText(text)}` :
    `@${from} on @${ownerName}'s photo: ${pushText(text)}`,
  mention: ({from, ownerName, text}) =>
    `@${from} mentioned you on @${ownerName}'s photo: ${pushText(text)}`,
};

// The key and the gaps of a photo push's words in the app (see pushAlert).
const PHOTO_THREAD_TEXT = {
  reaction: ({from, emoji, others}) => others > 0 ?
    ["reaction_others", from, others] : ["reaction", from, emoji],
  comment: ({from, text}) => ["comment", from, pushText(text)],
  reply: ({from, ownerName, text}) => from === ownerName ?
    ["reply_own", from, pushText(text)] :
    ["reply", from, ownerName, pushText(text)],
  mention: ({from, ownerName, text}) =>
    ["mention", from, ownerName, pushText(text)],
};

/**
 * The words of a thread push. A push about a night itself, which only older
 * versions of the app still cause, stays in English.
 * @param {*} features what the phone's token registered
 * @param {string} kind the push kind
 * @param {object} payload the push payload
 * @return {object} the alert
 */
function threadAlert(features, kind, payload) {
  if (payload.photoId == null) return {body: THREAD_COPY[kind](payload)};
  const [key, ...args] = PHOTO_THREAD_TEXT[kind](payload);
  return pushAlert(features, key, args, PHOTO_THREAD_COPY[kind](payload));
}

/**
 * Builds the notifier reactToNight and addComment call. A switch set to
 * false in notification_prefs/{uid} skips the push; a missing doc or key
 * means on. Users with no stored token, or whose app did not register the
 * "threads" feature, are skipped; dead tokens are deleted.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {Function} params.send (environment, token, payload) =>
 *     {status, reason}
 * @return {Function} (toUid, kind, payload) => Promise
 */
function notifyThread({db, send}) {
  return async (toUid, kind, payload) => {
    const isPhoto = payload.photoId != null;
    if (!Object.hasOwn(THREAD_COPY, kind)) {
      throw new Error(`unknown notification kind ${kind}`);
    }
    const ref = db.doc(`push_tokens/${toUid}`);
    const [prefs, snap] = await Promise.all([
      db.doc(`notification_prefs/${toUid}`).get(),
      ref.get(),
    ]);
    if (prefs.exists && prefs.data()[THREAD_PREF[kind]] === false) return;
    if (!snap.exists) return;
    const {token, environment, features} = snap.data();
    // An app too old to open a thread (or a photo), or to switch these pushes
    // off, never registered the feature and gets none of them.
    const needed = isPhoto ? "photos" : "threads";
    if (!Array.isArray(features) || !features.includes(needed)) return;
    // Only phones that know the activity bell get its badge and row ids.
    const activity = features.includes("activity") && payload.item != null;
    const badge = activity ?
      await activityBadge({db, uid: toUid, features}) : null;
    const result = await send(environment, token, {
      aps: {
        "alert": threadAlert(features, kind, payload),
        "sound": "default",
        // Notification Center groups each thread's pushes together.
        "thread-id": threadKey(payload.owner, payload.startedAt,
            payload.photoId),
        ...(badge === null ? {} : {badge}),
      },
      route: "thread",
      owner: payload.owner,
      started_at: payload.startedAt,
      ...(isPhoto ? {photo_id: payload.photoId} : {}),
      ...(activity ? {item: payload.item} : {}),
      ...(activity && payload.commentId ?
        {comment_id: payload.commentId} : {}),
    });
    if (tokenIsDead(result)) await ref.delete();
  };
}

/**
 * Deletes every thread on a person's nights, reactions, comments, rate
 * limits and push gates included. Account deletion runs it: nothing of
 * theirs may stay.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 */
async function deleteThreadsFor({db, uid}) {
  const threads = await db
      .collection("night_threads")
      .where("owner", "==", uid)
      .get();
  // A night with photo threads keeps limits and the photo push gate under
  // its own key, which may have no thread doc for the query to find.
  const nights = new Set();
  for (const thread of threads.docs) {
    const night = nightOfPhotoThread(thread.ref.path);
    if (night !== null) {
      await deleteItemsOfThread({db, thread: thread.id});
      nights.add(night);
    }
    await db.recursiveDelete(thread.ref);
  }
  for (const night of nights) await db.recursiveDelete(db.doc(night));
}

/**
 * Whether a snapshot is of a doc that exists and has not expired.
 * @param {object} snap a shared night snapshot
 * @param {number} now current time in ms
 * @return {boolean}
 */
function unexpiredDoc(snap, now) {
  const expiresAt = snap.exists && snap.data().expires_at &&
    snap.data().expires_at.toMillis();
  return expiresAt > now;
}

/**
 * The night a deleted shared_nights doc held, if it is really gone: not
 * while that night's unexpired ended copy still keeps it on friends' feeds,
 * nor once the main doc holds it again unexpired (the cleanup is retried,
 * maybe after incognito was turned off again). Shared by the thread and
 * photo cleanups so they agree.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 * @param {object|undefined} params.night the deleted doc's data, if any
 * @param {number} [params.now] current time in ms
 * @return {Promise<?number>} the night's started_at, or null if it stays
 */
async function goneNightOfMainDoc({db, uid, night, now = Date.now()}) {
  const startedAt = night && night.started_at;
  if (!Number.isFinite(startedAt)) return null;
  const [main, copy] = await Promise.all([
    db.doc(`shared_nights/${uid}`).get(),
    db.doc(`shared_nights/${uid}/ended/${startedAt}`).get(),
  ]);
  if (unexpiredDoc(main, now) && main.data().started_at === startedAt) {
    return null;
  }
  if (unexpiredDoc(copy, now)) return null;
  return startedAt;
}

/**
 * The night whose ended copy was deleted, if it is really gone: not while
 * the main shared_nights doc still holds that same night, nor once the copy
 * exists again unexpired (the cleanup is retried).
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 * @param {string} params.started the copy's id: the night's started_at
 * @param {number} [params.now] current time in ms
 * @return {Promise<?number>} the night's started_at, or null if it stays
 */
async function goneNightOfEndedCopy({db, uid, started, now = Date.now()}) {
  if (!/^\d+$/.test(started)) return null;
  const [main, copy] = await Promise.all([
    db.doc(`shared_nights/${uid}`).get(),
    db.doc(`shared_nights/${uid}/ended/${started}`).get(),
  ]);
  if (main.exists && String(main.data().started_at) === started) return null;
  if (unexpiredDoc(copy, now)) return null;
  return Number(started);
}

/**
 * Deletes the thread of the one night a deleted shared_nights doc held,
 * reactions, comments and rate limits included. Runs when that doc is
 * deleted (going incognito, deleting the night, TTL). Earlier nights'
 * threads stay, and so does this night's while its unexpired ended copy
 * keeps it on friends' feeds (a new incognito night deletes the main doc
 * still holding the previous, ended night); deleting that copy later runs
 * deleteThreadOfEndedCopy.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 * @param {object|undefined} params.night the deleted doc's data, if any
 * @param {number} [params.now] current time in ms
 */
async function deleteThreadOfNight({db, uid, night, now = Date.now()}) {
  const startedAt = await goneNightOfMainDoc({db, uid, night, now});
  if (startedAt === null) return;
  await dropNightThread({db, uid, startedAt, night, now});
}

/**
 * Deletes the thread of the night whose ended copy was deleted (that night
 * deleted or made incognito, TTL, account deletion), unless the main
 * shared_nights doc still holds that same night and so still shows it.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 * @param {string} params.started the copy's id: the night's started_at
 * @param {object|undefined} params.night the deleted copy's data, if any
 * @param {number} [params.now] current time in ms
 */
async function deleteThreadOfEndedCopy(
    {db, uid, started, night, now = Date.now()}) {
  const startedAt = await goneNightOfEndedCopy({db, uid, started, now});
  if (startedAt === null) return;
  await dropNightThread({db, uid, startedAt, night, now});
}

/**
 * Whether a deleted night had run its time, rather than being hidden or
 * deleted by its owner: then the bell keeps what it said about it.
 * @param {object|undefined} night the deleted shared night's data, if any
 * @param {number} now current time in ms
 * @return {boolean}
 */
function nightRanOut(night, now) {
  return Boolean(night && night.expires_at) &&
    night.expires_at.toMillis() <= now;
}

/**
 * Deletes a gone night's own thread and, when its owner took the night away,
 * the "started a night" rows it left in friends' bells.
 * @param {object} params
 * @param {object} params.db Firestore
 * @param {string} params.uid the night owner
 * @param {number} params.startedAt the night's started_at
 * @param {object|undefined} params.night the deleted doc's data, if any
 * @param {number} params.now current time in ms
 */
async function dropNightThread({db, uid, startedAt, night, now}) {
  const thread = nightKey(uid, startedAt);
  if (!nightRanOut(night, now)) await deleteItemsOfThread({db, thread});
  await db.recursiveDelete(db.doc(`night_threads/${thread}`));
}

module.exports = {
  REACTIONS, THREAD_GRACE_MS, PHOTO_REACTION_PUSHES,
  nightKey, threadKey, loadNight, visibleNight,
  reactToNight, addComment, deleteComment, getNightThread,
  notifyThread, deleteThreadsFor, deleteThreadOfNight,
  deleteThreadOfEndedCopy, goneNightOfMainDoc, goneNightOfEndedCopy,
  removeFromThread, photoIdOf, requirePhoto, nightRanOut,
};
