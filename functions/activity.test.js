const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp} = require("firebase-admin/firestore");
const {
  ACCEPTED_TTL_MS, REACTION_KEYS, reactionItemId, commentItemId,
  acceptedItemId, photoOfThread, photoFields, writeCommentItem,
  writeAcceptedItem, deleteItemsOfThread, deleteItemsOfComment,
  deleteAcceptedBetween, deleteActivityOf, activityBadge,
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

test("activity: a comment row is unopened and carries the comment",
    async () => {
      const db = memoryDb({});
      const expiresAt = Timestamp.fromMillis(NOW + 1000);
      const photo = photoFields({
        thread: THREAD, ownerName: "alice", post: {main_url: "main"},
      });
      await writeCommentItem({
        db, to: "B", kind: "reply", from: "C", fromName: "carla",
        commentId: "c1", text: "hi", photo, now: NOW, expiresAt,
      });
      assert.deepEqual(db.store.get("activity/B/items/c_c1"), {
        kind: "reply", at: NOW, opened: false, expires_at: expiresAt,
        from: "C", from_name: "carla", comment_id: "c1", text: "hi", ...photo,
      });
    });

test("activity: an accepted row lasts seven days", async () => {
  const db = memoryDb({});
  await writeAcceptedItem({
    db, to: "B", from: "C", fromName: "carla", now: NOW,
  });
  const row = db.store.get("activity/B/items/a_C");
  assert.equal(row.kind, "accepted");
  assert.equal(row.opened, false);
  assert.equal(row.from, "C");
  assert.equal(row.from_name, "carla");
  assert.equal(row.expires_at.toMillis(), NOW + 7 * 24 * 3600 * 1000);
  assert.equal(ACCEPTED_TTL_MS, 7 * 24 * 3600 * 1000);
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

test("activity: unfriending removes both accepted rows", async () => {
  const db = memoryDb({
    "activity/A/items/a_B": {kind: "accepted"},
    "activity/B/items/a_A": {kind: "accepted"},
    "activity/A/items/a_C": {kind: "accepted"},
  });
  await deleteAcceptedBetween({db, a: "A", b: "B"});
  assert.deepEqual([...db.store.keys()], ["activity/A/items/a_C"]);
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
