const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp} = require("firebase-admin/firestore");
const {
  reactToNight, addComment, removeFromThread, deleteThreadsFor,
  deleteThreadOfNight, deleteThreadOfEndedCopy,
} = require("./interactions");

const T = 1700000000000;
const NOW = T + 10 * 60 * 1000;
const MIN = 60 * 1000;
const P1 = "photoOne1";
const P2 = "photoTwo2";
const NIGHT = `night_threads/A_${T}`;

/**
 * An in-memory Firestore with the reads, queries and transactions the
 * thread callables use. Transactions run one after another, as Firestore's
 * locks make them.
 * @param {object} docs path to data
 * @return {object} the fake Firestore, with its store
 */
function memoryDb(docs) {
  const store = new Map(Object.entries(docs));
  let autoId = 0;
  const snap = (ref) => {
    const value = store.get(ref.path);
    return {exists: value !== undefined, id: ref.id, ref, data: () => value};
  };
  const children = (path) => [...store.keys()]
      .filter((key) => key.startsWith(`${path}/`) &&
        !key.slice(path.length + 1).includes("/"));
  const query = (path, filters = [], order = null, max = Infinity) => ({
    isQuery: true,
    where: (field, op, value) =>
      query(path, [...filters, [field, op, value]], order, max),
    orderBy: (field, dir = "asc") => query(path, filters, [field, dir], max),
    limit: (n) => query(path, filters, order, n),
    select: () => query(path, filters, order, max),
    run: () => {
      let docs = children(path).map((key) => snap(docRef(key)))
          .filter((s) => filters.every(([field, op, value]) =>
            op === "==" && s.data()[field] === value));
      if (order) {
        const [field, dir] = order;
        docs = docs.sort((a, b) => (a.data()[field] - b.data()[field]) *
          (dir === "desc" ? -1 : 1));
      }
      docs = docs.slice(0, max);
      return {docs, size: docs.length};
    },
    get: async () => query(path, filters, order, max).run(),
  });
  const collectionRef = (path) => ({
    ...query(path),
    doc: (id) => docRef(`${path}/${id || `auto${String(++autoId)
        .padStart(16, "0")}`}`),
  });
  const docRef = (path) => ({
    path,
    id: path.split("/").pop(),
    get: async () => snap(docRef(path)),
    collection: (name) => collectionRef(`${path}/${name}`),
  });
  const tx = {
    get: async (target) => target.isQuery ? target.run() : snap(target),
    set: (ref, value, options) => {
      store.set(ref.path, options && options.merge ?
        {...(store.get(ref.path) || {}), ...value} : value);
    },
    delete: (ref) => store.delete(ref.path),
  };
  let queue = Promise.resolve();
  return {
    store,
    doc: docRef,
    collection: collectionRef,
    runTransaction: (fn) => {
      const result = queue.then(() => fn(tx));
      queue = result.catch(() => {});
      return result;
    },
    recursiveDelete: async (ref) => {
      for (const key of [...store.keys()]) {
        if (key === ref.path || key.startsWith(`${ref.path}/`)) {
          store.delete(key);
        }
      }
    },
  };
}

/**
 * Owner A's live night T with photos P1 and P2; B, C and D are A's friends.
 * @return {object} the fake Firestore
 */
function nightDb() {
  const docs = {
    "shared_nights/A": {
      started_at: T, expires_at: Timestamp.fromMillis(NOW + 60 * MIN),
    },
    [`night_photos/A/nights/${T}/photos/${P1}`]: {taken_at: T},
    [`night_photos/A/nights/${T}/photos/${P2}`]: {taken_at: T},
  };
  for (const [uid, username] of [["A", "alice"], ["B", "bobby"],
    ["C", "carla"], ["D", "dina"]]) {
    docs[`public_profiles/${uid}`] = {username};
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
