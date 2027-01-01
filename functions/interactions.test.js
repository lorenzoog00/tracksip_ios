const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp} = require("firebase-admin/firestore");
const {
  reactToNight, addComment, deleteComment, removeFromThread, deleteThreadsFor,
  deleteThreadOfNight, deleteThreadOfEndedCopy, notifyThread,
} = require("./interactions");
const {memoryDb} = require("./testing/memory-db");

const T = 1700000000000;
const NOW = T + 10 * 60 * 1000;
const MIN = 60 * 1000;
const P1 = "photoOne1";
const P2 = "photoTwo2";
const NIGHT = `night_threads/A_${T}`;

/**
 * Owner A's live night T with photos P1 and P2; B, C and D are A's friends.
 * @return {object} the fake Firestore
 */
function nightDb() {
  const docs = {
    "shared_nights/A": {
      started_at: T, expires_at: Timestamp.fromMillis(NOW + 60 * MIN),
    },
    [`night_photos/A/nights/${T}/photos/${P1}`]:
        {taken_at: T, main_feed_url: "https://img.test/p1.jpg"},
    [`night_photos/A/nights/${T}/photos/${P2}`]: {taken_at: T},
  };
  for (const [uid, username] of [["A", "alice"], ["B", "bobby"],
    ["C", "carla"], ["D", "dina"]]) {
    docs[`public_profiles/${uid}`] = {username};
    docs[`usernames/${username}`] = {uid};
    if (uid !== "A") docs[`friendships/A/friends/${uid}`] = {};
  }
  return memoryDb(docs);
}

const recorder = () => {
  const calls = [];
  return {calls, notify: async (to, kind, payload) =>
    calls.push({to, kind, payload})};
};

const say = (db, uid, text, now, photoId) => addComment({
  db, uid, now, notify: recorder().notify,
  data: {owner: "A", startedAt: T, text, ...(photoId ? {photoId} : {})},
});

const exhausted = (message) => (e) =>
  e.code === "resource-exhausted" && e.message === message;

test("comments across a night's photo threads share the night's limit " +
    "and gap", async () => {
  const db = nightDb();
  await say(db, "B", "one", NOW, P1);
  // The person's limit lives on the night, never on the photo's thread.
  assert.deepEqual(
      {...db.store.get(`${NIGHT}/limits/B`), expires_at: undefined},
      {count: 1, last_at: NOW, expires_at: undefined});
  assert.equal(db.store.has(`${NIGHT}_${P1}/limits/B`), false);
  assert.equal(db.store.has(NIGHT), false);
  // The 3 s gap holds across photos and the night's own thread.
  for (const photoId of [P2, P1, undefined]) {
    await assert.rejects(say(db, "B", "two", NOW + 1000, photoId),
        exhausted("Slow down a little."));
  }
  // Someone else isn't held up.
  await say(db, "C", "hi", NOW + 1000, P2);
  await say(db, "B", "two", NOW + 3000, P2);
  await say(db, "B", "three", NOW + 6000);
  assert.equal(db.store.get(`${NIGHT}/limits/B`).count, 3);
  // 50 a night, wherever they were written.
  db.store.set(`${NIGHT}/limits/B`,
      {...db.store.get(`${NIGHT}/limits/B`), count: 50});
  for (const photoId of [P1, P2, undefined]) {
    await assert.rejects(say(db, "B", "again", NOW + MIN, photoId),
        exhausted("That's the comment limit for this night."));
  }
});

test("photo reaction pushes: one per reactor per night, 15 minutes apart " +
    "per night", async () => {
  const db = nightDb();
  const react = async (uid, photoId, at) => {
    const {calls, notify} = recorder();
    await reactToNight({db, uid, notify, now: NOW + at,
      data: {owner: "A", startedAt: T, emoji: "beer",
        ...(photoId ? {photoId} : {})}});
    return calls;
  };
  const pushed = await react("B", P1, 0);
  assert.equal(pushed.length, 1);
  assert.equal(pushed[0].payload.photoId, P1);
  assert.equal(pushed[0].payload.others, 0);
  // B already pushed A tonight: no second push for another photo.
  assert.deepEqual(await react("B", P2, MIN), []);
  // Another friend inside the night's gap waits on that photo's list.
  assert.deepEqual(await react("C", P2, 2 * MIN), []);
  assert.deepEqual(db.store.get(`${NIGHT}_${P2}`).unpushed_reactors, ["C"]);
  // Past the gap the next push counts the photo's waiting reactors.
  const later = await react("D", P2, 16 * MIN);
  assert.equal(later.length, 1);
  assert.equal(later[0].payload.photoId, P2);
  assert.equal(later[0].payload.others, 1);
  assert.deepEqual(db.store.get(`${NIGHT}_${P2}`).unpushed_reactors, []);
  // The gate is the night's; photo threads keep no push state of their own.
  const gate = db.store.get(`${NIGHT}/limits/photo_reactions`);
  assert.deepEqual(gate.pushed_reactors, ["B", "D"]);
  assert.equal(gate.last_reaction_push_at, NOW + 16 * MIN);
  assert.ok(gate.expires_at instanceof Timestamp);
  for (const photoId of [P1, P2]) {
    const summary = db.store.get(`${NIGHT}_${photoId}`);
    assert.equal("pushed_reactors" in summary, false);
    assert.equal("last_reaction_push_at" in summary, false);
    assert.equal(summary.reactions.beer, photoId === P1 ? 1 : 3);
  }
  // The night's own thread keeps its own gate, unchanged.
  assert.equal(db.store.has(NIGHT), false);
  assert.equal((await react("B", undefined, 17 * MIN)).length, 1);
  assert.deepEqual(db.store.get(NIGHT).pushed_reactors, ["B"]);
});

test("account deletion clears a commenter's night-level limit and photo " +
    "push state", async () => {
  const db = nightDb();
  await say(db, "B", "nice", NOW, P1);
  await reactToNight({db, uid: "B", notify: recorder().notify, now: NOW,
    data: {owner: "A", startedAt: T, photoId: P1, emoji: "beer"}});
  await reactToNight({db, uid: "C", notify: recorder().notify, now: NOW + MIN,
    data: {owner: "A", startedAt: T, photoId: P2, emoji: "beer"}});
  db.store.set(`${NIGHT}/limits/photo_reactions`, {
    ...db.store.get(`${NIGHT}/limits/photo_reactions`),
    pushed_reactors: ["B", "C"],
  });
  await removeFromThread({db, threadRef: db.doc(`${NIGHT}_${P1}`), uid: "B"});
  assert.equal(db.store.has(`${NIGHT}/limits/B`), false);
  assert.deepEqual(
      db.store.get(`${NIGHT}/limits/photo_reactions`).pushed_reactors, ["C"]);
  assert.equal(db.store.get(`${NIGHT}_${P1}`).comment_count, 0);
  assert.deepEqual(db.store.get(`${NIGHT}_${P1}`).reactors, []);
});

test("deleting an owner's threads takes the night-level docs of a night " +
    "with only photo threads", async () => {
  const db = nightDb();
  await say(db, "B", "nice", NOW, P1);
  await reactToNight({db, uid: "C", notify: recorder().notify, now: NOW,
    data: {owner: "A", startedAt: T, photoId: P2, emoji: "beer"}});
  assert.equal(db.store.has(NIGHT), false);
  await deleteThreadsFor({db, uid: "A"});
  const left = [...db.store.keys()].filter((key) =>
    key.startsWith("night_threads/"));
  assert.deepEqual(left, []);
});

test("a night its owner took away leaves no bell row; one that ran out does",
    async () => {
      const row = `activity/B/items/n_A_${T}`;
      for (const [expiresAt, stays] of [[NOW + MIN, false], [NOW, true]]) {
        const db = nightDb();
        db.store.delete("shared_nights/A");
        db.store.set(row, {kind: "night", from: "A", thread: `A_${T}`});
        await deleteThreadOfNight({
          db, uid: "A", now: NOW,
          night: {started_at: T, expires_at: Timestamp.fromMillis(expiresAt)},
        });
        assert.equal(db.store.has(row), stays);
      }
    });

test("a phone with the inbox gets the key of the words, not the words",
    async () => {
      const db = nightDb();
      db.store.set("push_tokens/A", {...TOKEN,
        features: ["threads", "nights", "photos", "activity", "inbox"]});
      const {sent, send} = sender();
      const notify = notifyThread({db, send});
      await notify("A", "comment", photoPayload);
      await notify("A", "reaction", {...photoPayload, emoji: "🍺"});
      await notify("A", "reaction", {...photoPayload, emoji: "🍺", others: 2});
      await notify("A", "reply", {...photoPayload, from: "alice"});
      await notify("A", "reply", photoPayload);
      await notify("A", "mention", photoPayload);
      assert.deepEqual(sent.map((push) => push.payload.aps.alert), [
        {"loc-key": "push.comment", "loc-args": ["bobby", "hi"]},
        {"loc-key": "push.reaction", "loc-args": ["bobby", "🍺"]},
        {"loc-key": "push.reaction_others", "loc-args": ["bobby", "2"]},
        {"loc-key": "push.reply_own", "loc-args": ["alice", "hi"]},
        {"loc-key": "push.reply", "loc-args": ["bobby", "alice", "hi"]},
        {"loc-key": "push.mention", "loc-args": ["bobby", "alice", "hi"]},
      ]);
      // About a night itself: no words in the app for those.
      await notify("A", "comment", {...photoPayload, photoId: null});
      assert.deepEqual(sent[6].payload.aps.alert,
          {body: "@bobby commented: hi"});
    });

test("a retried thread cleanup keeps a night that came back", async () => {
  const db = nightDb();
  await say(db, "B", "nice", NOW);
  const threadDocs = () => [...db.store.keys()]
      .filter((key) => key.startsWith(NIGHT));
  const before = threadDocs();
  // The main doc holds the night again, unexpired.
  await deleteThreadOfNight({db, uid: "A", night: {started_at: T}, now: NOW});
  assert.deepEqual(threadDocs(), before);
  // An ended copy written again, unexpired.
  db.store.delete("shared_nights/A");
  db.store.set(`shared_nights/A/ended/${T}`,
      {started_at: T, expires_at: Timestamp.fromMillis(NOW + MIN)});
  await deleteThreadOfEndedCopy({db, uid: "A", started: String(T), now: NOW});
  assert.deepEqual(threadDocs(), before);
  // Gone for real: the thread goes.
  db.store.delete(`shared_nights/A/ended/${T}`);
  await deleteThreadOfEndedCopy({db, uid: "A", started: String(T), now: NOW});
  assert.deepEqual(threadDocs(), []);
});

const rowsOf = (db, uid) => [...db.store.keys()]
    .filter((key) => key.startsWith(`activity/${uid}/items/`));
const rowOf = (db, uid, id) => db.store.get(`activity/${uid}/items/${id}`);
const allRows = (db) => [...db.store.keys()]
    .filter((key) => key.startsWith("activity/"));
const reactTo = (db, uid, photoId, emoji, now, notify = recorder().notify) =>
  reactToNight({db, uid, notify, now,
    data: {owner: "A", startedAt: T, photoId, emoji}});

test("a photo comment writes rows for the owner, earlier commenters and " +
    "mentions before pushing", async () => {
  const db = nightDb();
  await say(db, "B", "first", NOW, P1);
  const calls = [];
  const notify = async (to, kind, payload) => {
    calls.push({to, kind, payload, rows: rowsOf(db, to)});
  };
  const {id} = await addComment({db, uid: "C", notify, now: NOW + MIN,
    data: {owner: "A", startedAt: T, photoId: P1, text: "hey @dina"}});
  const item = `c_${id}`;
  const thread = `A_${T}_${P1}`;
  assert.deepEqual(rowOf(db, "A", item), {
    kind: "comment", at: NOW + MIN, opened: false,
    expires_at: rowOf(db, "A", item).expires_at,
    from: "C", from_name: "carla", comment_id: id, text: "hey @dina",
    thread, owner: "A", owner_name: "alice", started_at: T, photo_id: P1,
    thumb_url: "https://img.test/p1.jpg", preview: null,
  });
  assert.ok(rowOf(db, "A", item).expires_at instanceof Timestamp);
  assert.equal(rowOf(db, "B", item).kind, "reply");
  assert.equal(rowOf(db, "D", item).kind, "mention");
  assert.equal(rowsOf(db, "C").length, 0);
  assert.deepEqual(calls.map((c) => c.to).sort(), ["A", "B", "D"]);
  for (const call of calls) {
    assert.equal(call.payload.item, item);
    assert.equal(call.payload.commentId, id);
    assert.ok(call.rows.includes(`activity/${call.to}/items/${item}`),
        "the row exists when the push goes out");
  }
});

test("no comment row for the author, a blocked person or someone who no " +
    "longer sees the night", async () => {
  const db = nightDb();
  await say(db, "B", "first", NOW, P1);
  db.store.set("blocks/B/blocked/C", {uid: "C"});
  db.store.delete("friendships/A/friends/D");
  const {id} = await say(db, "C", "hey @dina", NOW + MIN, P1);
  assert.equal(rowOf(db, "B", `c_${id}`), undefined);
  assert.equal(rowOf(db, "D", `c_${id}`), undefined);
  assert.equal(rowOf(db, "C", `c_${id}`), undefined);
  assert.equal(rowOf(db, "A", `c_${id}`).kind, "comment");
});

test("no reply row for an earlier commenter who no longer sees the night",
    async () => {
      const db = nightDb();
      await say(db, "B", "first", NOW, P1);
      db.store.delete("friendships/A/friends/B");
      const {id} = await say(db, "C", "second", NOW + MIN, P1);
      assert.equal(rowOf(db, "B", `c_${id}`), undefined);
      assert.equal(rowOf(db, "A", `c_${id}`).kind, "comment");
    });

test("the owner commenting gives earlier commenters a reply from the " +
    "owner", async () => {
  const db = nightDb();
  await say(db, "B", "first", NOW, P1);
  const {id} = await say(db, "A", "thanks", NOW + MIN, P1);
  const row = rowOf(db, "B", `c_${id}`);
  assert.equal(row.kind, "reply");
  assert.equal(row.from, "A");
  assert.equal(rowsOf(db, "A").length, 1);
});

test("a night comment writes no row", async () => {
  const db = nightDb();
  await say(db, "B", "first", NOW);
  await say(db, "C", "hey @dina", NOW + MIN);
  assert.deepEqual(allRows(db), []);
});

test("a photo's reactions keep one row for its owner", async () => {
  const db = nightDb();
  const {calls, notify} = recorder();
  await reactTo(db, "B", P1, "beer", NOW, notify);
  await reactTo(db, "C", P1, "water", NOW + MIN);
  const id = `r_A_${T}_${P1}`;
  const row = rowOf(db, "A", id);
  assert.equal(row.kind, "reaction");
  assert.equal(row.count, 2);
  assert.deepEqual(row.emojis, {beer: 1, water: 1});
  assert.equal(row.opened, false);
  assert.equal(row.thumb_url, "https://img.test/p1.jpg");
  assert.equal(row.owner_name, "alice");
  assert.equal(calls[0].payload.item, id);
  await reactTo(db, "B", P2, "beer", NOW + 2 * MIN);
  assert.deepEqual(rowsOf(db, "A").sort(), [
    `activity/A/items/${id}`, `activity/A/items/r_A_${T}_${P2}`,
  ]);
});

test("a repeated reaction changes nothing and the owner's own writes no " +
    "row", async () => {
  const db = nightDb();
  await reactTo(db, "A", P1, "beer", NOW);
  assert.deepEqual(allRows(db), []);
  await reactTo(db, "B", P1, "beer", NOW);
  const id = `r_A_${T}_${P1}`;
  db.store.set(`activity/A/items/${id}`,
      {...rowOf(db, "A", id), opened: true});
  await reactTo(db, "B", P1, "beer", NOW + MIN);
  assert.equal(rowOf(db, "A", id).opened, true);
  // The owner changing their own reaction leaves B's row as it was.
  await reactTo(db, "A", P1, "water", NOW + 2 * MIN);
  assert.equal(rowOf(db, "A", id).opened, true);
  assert.equal(rowOf(db, "A", id).at, NOW);
});

test("taking reactions back renames the row, and the last one removes it",
    async () => {
      const db = nightDb();
      await reactTo(db, "B", P1, "beer", NOW);
      await reactTo(db, "C", P1, "water", NOW + MIN);
      const id = `r_A_${T}_${P1}`;
      await reactTo(db, "B", P1, null, NOW + 2 * MIN);
      const row = rowOf(db, "A", id);
      assert.equal(row.count, 1);
      assert.deepEqual(row.emojis, {water: 1});
      assert.deepEqual(row.reactors.map((r) => r.uid), ["C"]);
      await reactTo(db, "C", P1, null, NOW + 3 * MIN);
      assert.equal(rowOf(db, "A", id), undefined);
    });

test("deleting a comment deletes its rows", async () => {
  const db = nightDb();
  const first = await say(db, "B", "first", NOW, P1);
  const second = await say(db, "C", "hey @dina", NOW + MIN, P1);
  await deleteComment({db, uid: "C", now: NOW + 2 * MIN,
    data: {owner: "A", startedAt: T, photoId: P1, commentId: second.id}});
  assert.deepEqual(allRows(db), [`activity/A/items/c_${first.id}`]);
});

test("deleting a comment still succeeds when its rows can't be removed",
    async (t) => {
      t.mock.method(console, "error", () => {});
      const db = nightDb();
      const {id} = await say(db, "B", "first", NOW, P1);
      const broken = {...db, collectionGroup: () => {
        throw new Error("boom");
      }};
      const result = await deleteComment({db: broken, uid: "B",
        now: NOW + MIN,
        data: {owner: "A", startedAt: T, photoId: P1, commentId: id}});
      assert.deepEqual(result, {status: "deleted"});
      assert.equal(console.error.mock.callCount(), 1);
    });

test("deleting an owner's threads deletes the rows of their photos",
    async () => {
      const db = nightDb();
      await say(db, "B", "first", NOW, P1);
      await say(db, "C", "hey @dina", NOW + MIN, P1);
      await reactTo(db, "B", P2, "beer", NOW + 2 * MIN);
      assert.ok(allRows(db).length > 0);
      await deleteThreadsFor({db, uid: "A"});
      assert.deepEqual(allRows(db), []);
    });

test("a failing row write neither fails the comment nor skips its push",
    async (t) => {
      t.mock.method(console, "error", () => {});
      const db = nightDb();
      const broken = {...db, collection: (name) => name === "activity" ?
        {doc: () => ({collection: () => ({doc: () => ({
          set: async () => {
            throw new Error("boom");
          },
        })})})} : db.collection(name)};
      const {calls, notify} = recorder();
      await addComment({db: broken, uid: "B", notify, now: NOW,
        data: {owner: "A", startedAt: T, photoId: P1, text: "first"}});
      assert.equal(calls.length, 1);
      assert.equal(console.error.mock.callCount(), 1);
    });

const TOKEN = {token: "tok", environment: "development"};
const sender = () => {
  const sent = [];
  return {sent, send: async (environment, token, payload) => {
    sent.push({environment, token, payload});
    return {status: 200};
  }};
};
const photoPayload = {
  from: "bobby", owner: "A", ownerName: "alice", startedAt: T, text: "hi",
  photoId: P1, commentId: "x", item: "c_x",
};

test("thread pushes carry badge, item and comment id only to activity " +
    "phones", async () => {
  const db = nightDb();
  db.store.set("push_tokens/A",
      {...TOKEN, features: ["threads", "nights", "photos", "activity"]});
  db.store.set("activity/A/items/c_x", {kind: "comment", opened: false,
    at: NOW});
  const {sent, send} = sender();
  await notifyThread({db, send})("A", "comment", photoPayload);
  assert.deepEqual(sent[0].payload, {
    aps: {"alert": {body: "@bobby commented on your photo: hi"},
      "sound": "default", "thread-id": `A_${T}_${P1}`, "badge": 1},
    route: "thread", owner: "A", started_at: T, photo_id: P1,
    item: "c_x", comment_id: "x",
  });
  // A phone without the activity feature gets today's payload, untouched.
  db.store.set("push_tokens/A",
      {...TOKEN, features: ["threads", "nights", "photos"]});
  await notifyThread({db, send})("A", "comment", photoPayload);
  assert.deepEqual(sent[1].payload, {
    aps: {"alert": {body: "@bobby commented on your photo: hi"},
      "sound": "default", "thread-id": `A_${T}_${P1}`},
    route: "thread", owner: "A", started_at: T, photo_id: P1,
  });
});

test("a push without an item carries no badge even on activity phones",
    async () => {
      const db = nightDb();
      db.store.set("push_tokens/A",
          {...TOKEN, features: ["threads", "nights", "photos", "activity"]});
      const {sent, send} = sender();
      const plain = {...photoPayload};
      delete plain.item;
      delete plain.commentId;
      await notifyThread({db, send})("A", "comment", plain);
      assert.deepEqual(Object.keys(sent[0].payload).sort(),
          ["aps", "owner", "photo_id", "route", "started_at"]);
      assert.equal("badge" in sent[0].payload.aps, false);
    });

test("a failed badge count still sends the push without a badge",
    async (t) => {
      t.mock.method(console, "error", () => {});
      const db = nightDb();
      db.store.set("push_tokens/A",
          {...TOKEN, features: ["threads", "nights", "photos", "activity"]});
      const broken = {...db, collection: (name) => {
        if (name === "activity") throw new Error("boom");
        return db.collection(name);
      }};
      const {sent, send} = sender();
      await notifyThread({db: broken, send})("A", "comment", photoPayload);
      assert.equal(sent.length, 1);
      assert.equal("badge" in sent[0].payload.aps, false);
      assert.equal(sent[0].payload.item, "c_x");
      assert.equal(sent[0].payload.comment_id, "x");
    });

test("a switched-off push still writes the row", async () => {
  const db = nightDb();
  db.store.set("push_tokens/A",
      {...TOKEN, features: ["threads", "nights", "photos", "activity"]});
  db.store.set("notification_prefs/A", {comments: false});
  const {sent, send} = sender();
  const {id} = await addComment({db, uid: "B", now: NOW,
    notify: notifyThread({db, send}),
    data: {owner: "A", startedAt: T, photoId: P1, text: "first"}});
  assert.equal(sent.length, 0);
  assert.equal(rowOf(db, "A", `c_${id}`).kind, "comment");
});
