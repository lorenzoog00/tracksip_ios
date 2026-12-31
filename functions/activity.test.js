const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp} = require("firebase-admin/firestore");
const {
  ROW_TTL_MS, REACTION_KEYS, reactionItemId, commentItemId,
  acceptedItemId, photoOfThread, photoFields, writeCommentItem,
  writeAcceptedItem, deleteItemsOfThread, deleteItemsOfComment,
  deleteActivityOf, writeContactItem, activityBadge,
  rebuildReactionItem, deleteItemsBetween, writeFriendsItem,
  writeNightItem, retireItemsOfThread,
} = require("./activity");
const {memoryDb} = require("./testing/memory-db");

const T = 1700000000000;
const NOW = T + 10 * 60 * 1000;
const P1 = "photoOne1";
const THREAD = "A_" + T + "_" + P1;

test("activity: row ids are fixed per photo, comment and friend", () => {
  assert.equal(reactionItemId(THREAD), "r_" + THREAD);
  assert.equal(commentItemId("c1"), "c_c1");
  assert.equal(acceptedItemId("B"), "a_B");
  assert.deepEqual(photoOfThread(THREAD),
      {owner: "A", startedAt: T, photoId: P1});
  assert.equal(photoOfThread("A_" + T), null);
});

test("activity: a photo row points at the feed copy and its preview", () => {
  const preview = {kind: "blur"};
  const both = photoFields({
    thread: THREAD, ownerName: "alice", post: {
      main_url: "main", main_feed_url: "feed", preview,
    },
  });
  assert.deepEqual(both, {
    thread: THREAD, owner: "A", owner_name: "alice", started_at: T,
    photo_id: P1, thumb_url: "feed", preview,
  });
  const noFeed = photoFields({
    thread: THREAD, ownerName: "alice", post: {main_url: "main"},
  });
  assert.equal(noFeed.thumb_url, "main");
  assert.equal(noFeed.preview, null);
});

// When the photos' threads expire: long before a month.
const THREAD_END = Timestamp.fromMillis(NOW + 72 * 3600 * 1000);

test("activity: a comment row is unopened and goes with the photo's thread",
    async () => {
      const db = memoryDb({});
      const photo = photoFields({
        thread: THREAD, ownerName: "alice", post: {main_url: "main"},
      });
      await writeCommentItem({
        db, to: "B", kind: "reply", from: "C", fromName: "carla",
        commentId: "c1", text: "hi", photo, now: NOW, expiresAt: THREAD_END,
      });
      assert.deepEqual(db.store.get("activity/B/items/c_c1"), {
        kind: "reply", at: NOW, opened: false, expires_at: THREAD_END,
        from: "C", from_name: "carla", comment_id: "c1", text: "hi", ...photo,
      });
    });

test("activity: an accepted row lasts thirty days", async () => {
  const db = memoryDb({});
  await writeAcceptedItem({
    db, to: "B", from: "C", fromName: "carla", now: NOW,
  });
  const row = db.store.get("activity/B/items/a_C");
  assert.equal(row.kind, "accepted");
  assert.equal(row.opened, false);
  assert.equal(row.from, "C");
  assert.equal(row.from_name, "carla");
  assert.equal(row.expires_at.toMillis(), NOW + ROW_TTL_MS);
  assert.equal(ROW_TTL_MS, 30 * 24 * 3600 * 1000);
});

test("activity: who accepted keeps an opened row naming the new friend",
    async () => {
      const db = memoryDb({});
      await writeFriendsItem({
        db, to: "C", from: "B", fromName: "bobby", now: NOW,
      });
      assert.deepEqual(db.store.get("activity/C/items/f_B"), {
        kind: "friends", at: NOW, opened: true, from: "B", from_name: "bobby",
        expires_at: Timestamp.fromMillis(NOW + ROW_TTL_MS),
      });
      // They did it themselves: nothing to count on the app's icon.
      assert.equal(await activityBadge({db, uid: "C"}), 0);
    });

test("activity: a friend's night row carries the night and its thread",
    async () => {
      const db = memoryDb({});
      await writeNightItem({
        db, to: "B", from: "A", fromName: "alice", night: "A_" + T,
        startedAt: T, now: NOW,
      });
      assert.deepEqual(db.store.get("activity/B/items/n_A_" + T), {
        kind: "night", at: NOW, opened: false, from: "A", from_name: "alice",
        thread: "A_" + T, started_at: T,
        expires_at: Timestamp.fromMillis(NOW + ROW_TTL_MS),
      });
    });

test("activity: an expired night's rows only keep who did something",
    async () => {
      const db = memoryDb({
        "activity/A/items/r_1": {
          kind: "reaction", thread: THREAD, owner: "A", at: NOW, opened: false,
          thumb_url: "feed", preview: "AAA", emojis: {beer: 1, water: 1}, count: 2,
          reactors: [{uid: "B", username: "bobby", emoji: "beer"},
            {uid: "C", username: "carla", emoji: "water"}],
        },
        "activity/B/items/c_1": {
          kind: "reply", thread: THREAD, owner: "A", from: "C", text: "hi",
          at: NOW, expires_at: THREAD_END, thumb_url: "feed", preview: "AAA",
        },
        "activity/B/items/c_2": {thread: "other", thumb_url: "feed"},
      });
      await retireItemsOfThread({db, thread: THREAD});
      assert.deepEqual(db.store.get("activity/B/items/c_1"), {
        kind: "reply", thread: THREAD, owner: "A", from: "C", text: null,
        at: NOW, expires_at: Timestamp.fromMillis(NOW + ROW_TTL_MS),
        thumb_url: null, preview: null, retired: true, people: ["A"],
      });
      assert.deepEqual(db.store.get("activity/A/items/r_1"), {
        kind: "reaction", thread: THREAD, owner: "A", at: NOW, opened: false,
        expires_at: Timestamp.fromMillis(NOW + ROW_TTL_MS),
        thumb_url: null, preview: null, retired: true, people: ["A", "B", "C"],
        emojis: {}, count: 2,
        reactors: [{uid: "B", username: "bobby"},
          {uid: "C", username: "carla"}],
      });
      assert.equal(db.store.get("activity/B/items/c_2").thumb_url, "feed");
      // An app from before the inbox hides them, so its icon skips them.
      assert.equal(await activityBadge({db, uid: "A"}), 0);
      assert.equal(await activityBadge({db, uid: "A", features: ["inbox"]}), 1);
      // Nor does it know the rows of a night that started and of a contact.
      db.store.set("activity/A/items/n_1",
          {kind: "night", at: NOW, opened: false});
      await writeContactItem(
          {db, to: "A", from: "D", fromName: "dan", now: NOW});
      assert.deepEqual(db.store.get("activity/A/items/k_D"), {
        kind: "contact", at: NOW, opened: false, from: "D", from_name: "dan",
        expires_at: Timestamp.fromMillis(NOW + ROW_TTL_MS),
      });
      assert.equal(await activityBadge({db, uid: "A"}), 0);
      assert.equal(await activityBadge({db, uid: "A", features: ["inbox"]}), 3);
    });

test("activity: a retired row still goes with the people it names",
    async () => {
      const seed = () => memoryDb({
        "activity/A/items/r_1": {
          kind: "reaction", thread: THREAD, owner: "A", retired: true,
          people: ["A", "B"], reactors: [{uid: "B"}],
        },
        "activity/A/items/r_2": {
          kind: "reaction", thread: THREAD, owner: "A", retired: true,
          people: ["A", "D"], reactors: [{uid: "D"}],
        },
      });
      const deleted = seed();
      await deleteActivityOf({db: deleted, uid: "B"});
      assert.deepEqual([...deleted.store.keys()], ["activity/A/items/r_2"]);
      const blocked = seed();
      await deleteItemsBetween({db: blocked, a: "A", b: "B"});
      assert.deepEqual([...blocked.store.keys()], ["activity/A/items/r_2"]);
    });

test("activity: the badge counts unopened rows and requests since seen_at",
    async () => {
      const docs = {
        "activity/A": {seen_at: Timestamp.fromMillis(NOW - 10)},
        "activity/A/items/i1": {opened: false, at: NOW},
        "activity/A/items/i2": {opened: true, at: NOW},
        "activity/A/items/i3": {opened: false, at: NOW - 10},
        "activity/A/items/i4": {opened: false, at: NOW - 20},
        "friend_requests/q1": {to: "A", created_at: NOW},
        "friend_requests/q2": {to: "A", created_at: NOW - 20},
      };
      const db = memoryDb(docs);
      assert.equal(await activityBadge({db, uid: "A"}), 2);
      db.store.delete("activity/A");
      assert.equal(await activityBadge({db, uid: "A"}), 5);
    });

test("activity: the badge is null when counting fails", async (t) => {
  t.mock.method(console, "error", () => {});
  const db = {
    collection: () => {
      throw new Error("boom");
    },
  };
  assert.equal(await activityBadge({db, uid: "A"}), null);
});

test("activity: a thread's or a comment's rows go from every inbox",
    async () => {
      const seed = () => memoryDb({
        "activity/B/items/r_1": {thread: THREAD, comment_id: "c1"},
        "activity/C/items/r_1": {thread: THREAD, comment_id: "c2"},
        "activity/C/items/r_2": {thread: "A_" + T + "_other", comment_id: "c3"},
      });
      const byThread = seed();
      await deleteItemsOfThread({db: byThread, thread: THREAD});
      assert.deepEqual([...byThread.store.keys()], ["activity/C/items/r_2"]);
      const byComment = seed();
      await deleteItemsOfComment({db: byComment, commentId: "c1"});
      assert.deepEqual([...byComment.store.keys()].sort(),
          ["activity/C/items/r_1", "activity/C/items/r_2"]);
    });

test("activity: unfriending removes what each left in the other's bell",
    async () => {
      const db = memoryDb({
        "activity/A/items/a_B": {kind: "accepted", from: "B"},
        "activity/A/items/n_B": {kind: "night", from: "B"},
        "activity/A/items/c_1": {kind: "comment", from: "B", owner: "A"},
        // Someone else's reply, on B's photo.
        "activity/A/items/c_2": {kind: "reply", from: "C", owner: "B"},
        "activity/B/items/f_A": {kind: "friends", from: "A"},
        "activity/A/items/a_C": {kind: "accepted", from: "C"},
        "activity/C/items/n_B": {kind: "night", from: "B"},
        // Both reacted to A's photo, whose night is still shown.
        [ROW]: {kind: "reaction", thread: THREAD, owner: "A", count: 2},
        [REACTIONS + "B"]: {uid: "B", username: "bobby", emoji: "beer", at: 2},
        [REACTIONS + "C"]: {uid: "C", username: "carla", emoji: "beer", at: 1},
        // And to one whose night is over.
        "activity/A/items/r_old": {kind: "reaction", owner: "A", retired: true,
          reactors: [{uid: "C"}, {uid: "B"}]},
      });
      await deleteItemsBetween({db, a: "A", b: "B"});
      assert.deepEqual([...db.store.keys()].sort()
          .filter((key) => key.startsWith("activity")),
      ["activity/A/items/a_C", ROW, "activity/C/items/n_B"]);
      assert.deepEqual(db.store.get(ROW).reactors.map(({uid}) => uid), ["C"]);
      assert.equal(db.store.get(ROW).count, 1);
    });

test("activity: a deleted account's inbox and the rows it caused go",
    async () => {
      const db = memoryDb({
        "activity/U": {seen_at: Timestamp.fromMillis(NOW)},
        "activity/U/items/c_z": {from: "B"},
        "activity/B/items/c_x": {from: "U"},
        "activity/B/items/c_y": {from: "C"},
      });
      await deleteActivityOf({db, uid: "U"});
      assert.deepEqual([...db.store.keys()], ["activity/B/items/c_y"]);
    });

test("activity: reaction keys match the thread's", () => {
  assert.deepEqual(REACTION_KEYS,
      Object.keys(require("./interactions").REACTIONS));
});

const POST = {main_url: "https://m", main_feed_url: "https://f", preview: "AAA"};
const BUMP = {
  ownerName: "alice", post: POST, expiresAt: THREAD_END,
};
const ROW = "activity/A/items/r_" + THREAD;
const REACTIONS = "night_threads/" + THREAD + "/reactions/";

/**
 * A fake db with four people reacting to A's photo, oldest first.
 * @param {object} extra more docs
 * @return {object} the fake db
 */
function reactedDb(extra = {}) {
  const emojis = {B: "beer", C: "beer", D: "water", E: "beer"};
  const docs = {};
  Object.keys(emojis).forEach((uid, i) => {
    docs[REACTIONS + uid] = {
      uid, username: uid.toLowerCase() + "name", emoji: emojis[uid], at: i + 1,
    };
  });
  return memoryDb({...docs, ...extra});
}

test("activity: a new reaction makes the owner's row with the newest three " +
    "names", async () => {
  const db = reactedDb();
  await rebuildReactionItem({db, thread: THREAD, now: NOW, bump: BUMP});
  const row = db.store.get(ROW);
  assert.equal(row.count, 4);
  assert.deepEqual(row.emojis, {beer: 3, water: 1});
  assert.deepEqual(row.reactors.map((r) => r.uid), ["E", "D", "C"]);
  assert.equal(row.opened, false);
  assert.equal(row.at, NOW);
  assert.equal(row.thumb_url, "https://f");
  assert.equal(row.owner_name, "alice");
  assert.equal(row.kind, "reaction");
});

test("activity: a new or changed reaction reopens an opened row",
    async () => {
      const db = reactedDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
      await rebuildReactionItem({db, thread: THREAD, now: NOW, bump: BUMP});
      assert.equal(db.store.get(ROW).opened, false);
      assert.equal(db.store.get(ROW).at, NOW);
    });

test("activity: taking a reaction back renames without reopening",
    async () => {
      const db = reactedDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
      db.store.delete(REACTIONS + "E");
      await rebuildReactionItem({db, thread: THREAD, now: NOW});
      const row = db.store.get(ROW);
      assert.equal(row.opened, true);
      assert.equal(row.at, 5);
      assert.equal(row.count, 3);
      assert.deepEqual(row.reactors.map((r) => r.uid), ["D", "C", "B"]);
    });

test("activity: a row rebuilt without a person drops them and stays closed",
    async () => {
      const db = reactedDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
      db.store.delete(REACTIONS + "D");
      db.store.delete(REACTIONS + "E");
      await rebuildReactionItem({db, thread: THREAD, now: NOW, without: "B"});
      const row = db.store.get(ROW);
      assert.deepEqual(row.reactors.map((r) => r.uid), ["C"]);
      assert.equal(row.count, 1);
      assert.deepEqual(row.emojis, {beer: 1});
      assert.equal(row.opened, true);
      assert.equal(row.at, 5);
      // Their reaction doc is untouched: only the row leaves them out.
      assert.equal(db.store.has(REACTIONS + "B"), true);
    });

test("activity: without the only reactor deletes the row", async () => {
  const db = reactedDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
  for (const uid of ["C", "D", "E"]) db.store.delete(REACTIONS + uid);
  await rebuildReactionItem({db, thread: THREAD, now: NOW, without: "B"});
  assert.equal(db.store.has(ROW), false);
});

test("activity: taking back the only water leaves no water key",
    async () => {
      const db = reactedDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
      db.store.delete(REACTIONS + "D");
      await rebuildReactionItem({db, thread: THREAD, now: NOW});
      assert.deepEqual(db.store.get(ROW).emojis, {beer: 3});
    });

test("activity: taking a reaction back never creates a row", async () => {
  const db = reactedDb();
  await rebuildReactionItem({db, thread: THREAD, now: NOW});
  assert.equal(db.store.has(ROW), false);
});

test("activity: the row goes when nobody is left", async () => {
  const db = memoryDb({[ROW]: {kind: "reaction", opened: true, at: 5}});
  await rebuildReactionItem({db, thread: THREAD, now: NOW});
  assert.equal(db.store.has(ROW), false);
});

test("activity: the owner never counts", async () => {
  const db = reactedDb({
    [REACTIONS + "A"]: {uid: "A", username: "alice", emoji: "beer", at: 9},
  });
  await rebuildReactionItem({db, thread: THREAD, now: NOW, bump: BUMP});
  const row = db.store.get(ROW);
  assert.equal(row.count, 4);
  assert.equal(row.reactors.some((r) => r.uid === "A"), false);
});

test("activity: people with a block either way are left out", async () => {
  const db = reactedDb({
    "blocks/A/blocked/B": {uid: "B"},
    "blocks/C/blocked/A": {uid: "A"},
  });
  await rebuildReactionItem({db, thread: THREAD, now: NOW, bump: BUMP});
  const row = db.store.get(ROW);
  assert.deepEqual(row.reactors.map((r) => r.uid), ["E", "D"]);
  assert.equal(row.count, 2);
});

test("activity: a block removes rows both ways and renames reaction rows",
    async () => {
      const db = memoryDb({
        [REACTIONS + "B"]: {uid: "B", username: "b", emoji: "beer", at: 1},
        "activity/A/items/c_1": {kind: "reply", from: "B", owner: "A"},
        "activity/A/items/c_2": {kind: "reply", from: "D", owner: "B"},
        [ROW]: {kind: "reaction", thread: THREAD, owner: "A", opened: false},
        "activity/B/items/c_3": {kind: "reply", from: "A", owner: "B"},
        "blocks/A/blocked/B": {uid: "B"},
      });
      await deleteItemsBetween({db, a: "A", b: "B"});
      const left = [...db.store.keys()].filter((k) => k.startsWith("activity/"));
      assert.deepEqual(left, []);
    });
