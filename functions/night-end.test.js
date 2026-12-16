const {test} = require("node:test");
const assert = require("node:assert/strict");
const {Timestamp} = require("firebase-admin/firestore");
const {
  IDLE_MS, TAIL_MS, LOOKBACK_MS, SHARED_LIFETIME_MS,
  hasEnded, lastActivity, idleEndAt, showsOpenNight, endedSharedNight,
  endIdleNights,
} = require("./night-end");

const NOW = 1800000000000;
const HOUR = 3600000;
// Night n1 began 10 h ago; its last drink was 8 h ago, so it ends 7 h ago.
const S = NOW - 10 * HOUR;
const EVENT = "users/u/night_events/n1";
const END = NOW - 8 * HOUR + TAIL_MS;

/**
 * An in-memory stand-in for the slice of Firestore night-end.js uses. A
 * transaction's writes land when its function returns, in order, and are
 * recorded in writes.
 * @param {object} data path to doc data
 * @param {object} [opts]
 * @param {?Error} opts.failQuery what the collection-group query throws
 * @param {?string} opts.failRead a path whose read in a transaction throws
 * @return {object} the fake
 */
function fakeDb(data, {failQuery = null, failRead = null} = {}) {
  const store = new Map(Object.entries(data));
  const writes = [];
  const queries = [];
  let transactions = 0;
  const ref = (path) => ({kind: "doc", path, id: path.split("/").pop()});
  const snapOf = (path) => ({
    exists: store.has(path), ref: ref(path), data: () => store.get(path),
  });
  const docsIn = (collectionPath, keep) => [...store.keys()]
      .filter((p) => p.startsWith(`${collectionPath}/`) &&
        !p.slice(collectionPath.length + 1).includes("/"))
      .filter((p) => keep(store.get(p)))
      .map(snapOf);
  const query = (path, filters = []) => ({
    kind: "query",
    where: (field, op, value) => query(path, [...filters, [field, op, value]]),
    run: () => {
      const docs = docsIn(path, (v) => filters.every(([field, op, value]) => {
        assert.equal(op, "==");
        return v[field] === value;
      }));
      return {docs, size: docs.length};
    },
  });
  return {
    store, writes, queries,
    get transactions() {
      return transactions;
    },
    doc: ref,
    collection: (path) => query(path),
    collectionGroup: (name) => {
      const asked = {name, filters: [], fields: null};
      const q = {
        where: (field, op, value) => {
          asked.filters.push([field, op, value]);
          return q;
        },
        select: (...fields) => {
          asked.fields = fields;
          return q;
        },
        get: async () => {
          queries.push(asked);
          if (failQuery) throw failQuery;
          const docs = [...store.keys()].filter((p) => {
            const parts = p.split("/");
            return parts.length % 2 === 0 && parts[parts.length - 2] === name;
          }).filter((p) => asked.filters.every(([field, op, value]) => {
            const v = store.get(p)[field];
            return op === ">=" ? v >= value : op === "<=" && v <= value;
          })).map((p) => ({
            ref: ref(p),
            // Only the selected fields, as Firestore's select() returns.
            data: () => Object.fromEntries(Object.entries(store.get(p))
                .filter(([key]) => asked.fields.includes(key))),
          }));
          return {docs, size: docs.length};
        },
      };
      return q;
    },
    runTransaction: async (fn) => {
      transactions++;
      const pending = [];
      const tx = {
        get: async (target) => {
          if (target.kind === "query") return target.run();
          if (target.path === failRead) throw new Error("unavailable");
          return snapOf(target.path);
        },
        update: (target, fields) => {
          assert.ok(store.has(target.path), `update of missing ${target.path}`);
          pending.push(["update", target.path, fields]);
        },
        set: (target, value) => pending.push(["set", target.path, value]),
      };
      const result = await fn(tx);
      for (const [op, path, value] of pending) {
        writes.push([op, path, value]);
        store.set(path, op === "update" ? {...store.get(path), ...value} : value);
      }
      return result;
    },
  };
}

const night = (over = {}) => ({
  started_at: S, created_at: S, driving_mode: false, ...over,
});
const shared = (over = {}) => ({
  started_at: S,
  last_drink_at: NOW - 8 * HOUR,
  expires_at: Timestamp.fromMillis(NOW + 16 * HOUR),
  samples: [{t: S, b: 0.02}],
  drinks: [{name: "Beer"}],
  ...over,
});
const world = (over = {}) => ({
  [EVENT]: night(),
  "users/u/drink_entries/d1": {event_id: "n1", timestamp_ms: NOW - 9 * HOUR},
  "users/u/drink_entries/d2": {event_id: "n1", timestamp_ms: NOW - 8 * HOUR},
  // Another night's drink, logged since: not this night's activity.
  "users/u/drink_entries/d3": {event_id: "n0", timestamp_ms: NOW - HOUR},
  "shared_nights/u": shared(),
  "live_activities/u": {token: "ab", template: {eventId: "n1"}},
  ...over,
});

/**
 * Runs the job without its own logs.
 * @param {object} db the fake
 * @param {object} [over] more arguments
 * @return {Promise<object>} what it returned, and what it logged
 */
async function quietly(db, over = {}) {
  const logged = {log: [], warn: [], error: []};
  const saved = {};
  for (const level of Object.keys(logged)) {
    saved[level] = console[level];
    console[level] = (...args) => logged[level].push(args);
  }
  try {
    const result = await endIdleNights({db, now: NOW, ...over});
    return {result, logged};
  } finally {
    Object.assign(console, saved);
  }
}

test("a night's last activity is its latest sign of life", () => {
  assert.equal(lastActivity(night()), S);
  assert.equal(lastActivity(night({created_at: S + HOUR})), S + HOUR,
      "a night entered after it began");
  assert.equal(lastActivity(night({active_at: S + 2 * HOUR}),
      [S + HOUR, S + 30 * 60000]), S + 2 * HOUR);
  assert.equal(lastActivity(night({active_at: S + HOUR}), [S + 3 * HOUR]),
      S + 3 * HOUR, "a drink from a build without active_at");
  assert.equal(lastActivity(night({active_at: "soon", created_at: null}),
      [undefined, NaN, Infinity]), S);
  assert.equal(lastActivity({}), -Infinity);
});

test("an open night ends an hour after its last activity, 7 h on", () => {
  assert.equal(IDLE_MS, 7 * HOUR);
  assert.equal(TAIL_MS, HOUR);
  assert.equal(idleEndAt(NOW - IDLE_MS + 1, NOW), null);
  assert.equal(idleEndAt(NOW - IDLE_MS, NOW), NOW - IDLE_MS + HOUR);
  assert.equal(idleEndAt(NOW - 20 * HOUR, NOW), NOW - 19 * HOUR);
  assert.equal(idleEndAt(-Infinity, NOW), null);
  assert.equal(idleEndAt(NaN, NOW), null);
});

test("a night with any ended_at has ended", () => {
  assert.equal(hasEnded(night()), false);
  assert.equal(hasEnded(night({ended_at: null})), false);
  assert.equal(hasEnded(night({ended_at: 0})), true);
  assert.equal(hasEnded(night({ended_at: NOW})), true);
});

test("the shared night is the same night when its start is the same " +
    "second", () => {
  // Older builds kept fractions of a second in night_events; the shared
  // night has the whole second (SharedNight.wholeSecond).
  const fractional = night({started_at: S + 123.456});
  assert.equal(showsOpenNight(shared(), fractional), true);
  assert.equal(showsOpenNight(shared(), night()), true);
  assert.equal(showsOpenNight(shared({ended_at: null}), night()), true);
  assert.equal(showsOpenNight(shared({started_at: S + 1000}), fractional),
      false, "the next second");
  assert.equal(showsOpenNight(shared({started_at: S - 1000}), night()), false);
  assert.equal(showsOpenNight(shared({ended_at: S + HOUR}), night()), false,
      "already ended");
  assert.equal(showsOpenNight(shared({started_at: S + 0.5}), night()), false,
      "a start that can't name the ended copy");
  assert.equal(showsOpenNight(shared({started_at: String(S)}), night()), false);
  assert.equal(showsOpenNight(null, night()), false);
});

test("the ended shared night is the open one with its end, for a day", () => {
  const ended = endedSharedNight(shared(), END + 0.4);
  assert.deepEqual(ended, {
    ...shared(),
    ended_at: END,
    expires_at: Timestamp.fromMillis(END + 0.4 + SHARED_LIFETIME_MS),
  });
  assert.equal(SHARED_LIFETIME_MS, 24 * HOUR);
});

test("an idle night is ended, on friends' feeds and on the lock screen too",
    async () => {
      const db = fakeDb(world());
      const {result} = await quietly(db);
      assert.deepEqual(result, {checked: 1, ended: 1});
      const endedShared = {
        ...shared(),
        ended_at: END,
        expires_at: Timestamp.fromMillis(END + 24 * HOUR),
      };
      assert.deepEqual(db.writes, [
        ["update", EVENT, {ended_at: END, ended_by: "idle"}],
        ["update", "shared_nights/u",
          {ended_at: END, expires_at: endedShared.expires_at}],
        ["set", `shared_nights/u/ended/${S}`, endedShared],
        ["update", "live_activities/u", {endedAt: END}],
      ]);
      // Nights from 7 to 31 h ago, read with only what the first look needs.
      assert.deepEqual(db.queries, [{
        name: "night_events",
        filters: [
          ["started_at", ">=", NOW - LOOKBACK_MS],
          ["started_at", "<=", NOW - IDLE_MS],
        ],
        fields: ["started_at", "created_at", "active_at", "ended_at"],
      }]);
      // Run again: the night has ended, nothing more is written.
      db.writes.length = 0;
      await quietly(db);
      assert.deepEqual(db.writes, []);
    });

test("a night with activity in the last 7 hours is left open", async () => {
  // Seen from the night's own fields: no transaction at all.
  for (const over of [{active_at: NOW - 6 * HOUR},
    {created_at: NOW - 6 * HOUR}]) {
    const db = fakeDb(world({[EVENT]: night(over)}));
    const {result} = await quietly(db);
    assert.deepEqual(result, {checked: 1, ended: 0});
    assert.equal(db.transactions, 0);
    assert.deepEqual(db.writes, []);
  }
  // Only a drink says so: read in the transaction.
  const db = fakeDb(world({
    "users/u/drink_entries/d4": {
      event_id: "n1", timestamp_ms: NOW - IDLE_MS + 60000,
    },
  }));
  const {result} = await quietly(db);
  assert.deepEqual(result, {checked: 1, ended: 0});
  assert.equal(db.transactions, 1);
  assert.deepEqual(db.writes, []);
});

test("the end follows the latest activity, whichever kind", async () => {
  const db = fakeDb(world({[EVENT]: night({active_at: NOW - 7.5 * HOUR})}));
  await quietly(db);
  assert.deepEqual(db.writes[0],
      ["update", EVENT, {ended_at: NOW - 6.5 * HOUR, ended_by: "idle"}]);
});

test("ended nights, nights out of range and other paths are left alone",
    async () => {
      const db = fakeDb({
        [EVENT]: night({ended_at: S + HOUR}),
        "users/u/night_events/young": night({started_at: NOW - 6 * HOUR}),
        "users/u/night_events/old": night({started_at: NOW - 32 * HOUR}),
        "groups/g/night_events/n9": night(),
      });
      const {result} = await quietly(db);
      // Only the ended night and the stray doc are in the query's range.
      assert.deepEqual(result, {checked: 2, ended: 0});
      assert.equal(db.transactions, 0);
    });

test("a null ended_at is an open night", async () => {
  const db = fakeDb(world({[EVENT]: night({ended_at: null})}));
  const {result} = await quietly(db);
  assert.deepEqual(result, {checked: 1, ended: 1});
});

test("an incognito night ends without touching the shared night", async () => {
  const db = fakeDb(world({[EVENT]: night({incognito: true})}));
  await quietly(db);
  assert.deepEqual(db.writes.map(([op, path]) => [op, path]), [
    ["update", EVENT],
    ["update", "live_activities/u"],
  ]);
});

test("a shared night showing another night, or already ended, stays as it " +
    "is", async () => {
  for (const other of [shared({started_at: S + 1000}),
    shared({ended_at: S + 2 * HOUR}), null]) {
    const data = world({"shared_nights/u": other});
    if (other === null) delete data["shared_nights/u"];
    const db = fakeDb(data);
    await quietly(db);
    assert.deepEqual(db.writes.map(([op, path]) => [op, path]), [
      ["update", EVENT],
      ["update", "live_activities/u"],
    ]);
  }
});

test("a night from a build that kept fractions of a second still ends its " +
    "shared night", async () => {
  const db = fakeDb(world({[EVENT]: night({started_at: S + 123.456})}));
  await quietly(db);
  assert.deepEqual(db.writes.map(([op, path]) => [op, path]), [
    ["update", EVENT],
    ["update", "shared_nights/u"],
    ["set", `shared_nights/u/ended/${S}`],
    ["update", "live_activities/u"],
  ]);
});

test("a night past its day on friends' feeds is not put back on them",
    async () => {
      // Begun 31 h ago with nothing logged: it ended 30 h ago, and friends'
      // day of it ran out 6 h ago.
      const started = NOW - LOOKBACK_MS;
      const db = fakeDb({
        [EVENT]: night({started_at: started, created_at: started}),
        "shared_nights/u": shared({started_at: started}),
      });
      await quietly(db);
      assert.deepEqual(db.writes, [
        ["update", EVENT, {ended_at: started + HOUR, ended_by: "idle"}],
      ]);
    });

test("another night's Live Activity is not ended", async () => {
  const db = fakeDb(world({
    "live_activities/u": {token: "ab", template: {eventId: "n2"}},
  }));
  await quietly(db);
  assert.ok(!db.writes.some(([, path]) => path === "live_activities/u"));
});

test("an account being deleted is left to the deletion", async () => {
  const db = fakeDb(world({"account_deletions/u": {requested_at: NOW}}));
  const {result} = await quietly(db);
  assert.deepEqual(result, {checked: 1, ended: 0});
  assert.deepEqual(db.writes, []);
});

test("until the index is built the run logs and ends quietly", async () => {
  const building = Object.assign(new Error("The query requires an index"),
      {code: 9});
  const db = fakeDb(world(), {failQuery: building});
  const {result, logged} = await quietly(db);
  assert.deepEqual(result, {checked: 0, ended: 0});
  assert.equal(logged.warn.length, 1);
  // Anything else is a real failure.
  const down = Object.assign(new Error("unavailable"), {code: 14});
  await assert.rejects(quietly(fakeDb(world(), {failQuery: down})),
      /unavailable/);
});

test("a night that fails doesn't hold up the others", async () => {
  const data = world({
    "users/v/night_events/m1": night(),
    "shared_nights/v": shared(),
  });
  const db = fakeDb(data, {failRead: "shared_nights/u"});
  const {result, logged} = await quietly(db);
  assert.deepEqual(result, {checked: 2, ended: 1});
  assert.deepEqual(db.writes.map(([op, path]) => [op, path]), [
    ["update", "users/v/night_events/m1"],
    ["update", "shared_nights/v"],
    ["set", `shared_nights/v/ended/${S}`],
  ]);
  assert.equal(logged.error.length, 1);
});

test("a run stops taking on nights when its time is up", async () => {
  const db = fakeDb(world({
    "users/v/night_events/m1": night(),
  }));
  const times = [0, 0, 240 * 1000];
  const {result} = await quietly(db, {clock: () => times.shift()});
  assert.deepEqual(result, {checked: 2, ended: 1});
  assert.equal(db.transactions, 1);
});
