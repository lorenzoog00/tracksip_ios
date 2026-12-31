const {test} = require("node:test");
const assert = require("node:assert/strict");
const {lookupPhoneOwners} = require("./social");

/**
 * A stand-in for firebase-admin Auth. Every getUsers call is recorded, along
 * with the most calls that were ever in flight at once.
 * @param {Function} answer (identifiers, callIndex) => the call's result;
 *     throwing rejects that call
 * @return {object} {auth, calls, peak}: the stand-in, each call's
 *     identifiers, and peak() for the most calls in flight at once
 */
function fakeAuth(answer) {
  const calls = [];
  let inFlight = 0;
  let peak = 0;
  return {
    calls,
    peak: () => peak,
    auth: {
      getUsers: async (identifiers) => {
        const index = calls.push(identifiers) - 1;
        inFlight++;
        peak = Math.max(peak, inFlight);
        try {
          await Promise.resolve();
          return answer(identifiers, index);
        } finally {
          inFlight--;
        }
      },
    },
  };
}

/**
 * A logger that keeps what warn() was given.
 * @return {object} {log, warnings}: the logger and each warn() call's args
 */
function recordingLog() {
  const warnings = [];
  return {warnings, log: {warn: (...args) => warnings.push(args)}};
}

const phone = (n) => `+1415555${String(n).padStart(4, "0")}`;
const phones = (count) => Array.from({length: count}, (_, i) => phone(i));
const found = (ids) => ({
  users: ids.map(({phoneNumber}) => ({uid: `u${phoneNumber}`, phoneNumber})),
  notFound: [],
});

test("phone lookups go out 100 at a time, at most five at once", async () => {
  const asked = phones(701);
  const {auth, calls, peak} = fakeAuth(found);
  const {log, warnings} = recordingLog();
  const owners = await lookupPhoneOwners({auth, phones: asked, log});
  assert.deepEqual(calls.map((c) => c.length),
      [100, 100, 100, 100, 100, 100, 100, 1]);
  assert.deepEqual(calls.flat().map((c) => c.phoneNumber), asked);
  assert.equal(peak(), 5);
  assert.equal(owners.length, 701);
  assert.deepEqual(owners[0], {uid: `u${phone(0)}`, phone: phone(0)});
  assert.equal(warnings.length, 0);
});

test("disabled accounts are never matched", async () => {
  const {auth} = fakeAuth((ids) => ({
    users: ids.map(({phoneNumber}) => ({
      uid: `u${phoneNumber}`, phoneNumber, disabled: phoneNumber === phone(1),
    })),
    notFound: [],
  }));
  const owners = await lookupPhoneOwners({
    auth, phones: phones(3), log: recordingLog().log,
  });
  assert.deepEqual(owners.map((o) => o.phone), [phone(0), phone(2)]);
});

test("a failed lookup batch is skipped and the others still answer", async () => {
  // Seven batches: the second of the first wave and the first of the second
  // fail, with the numbers in the error the way a real one might quote them.
  const {auth, calls} = fakeAuth((ids, index) => {
    if (index === 1 || index === 5) {
      throw new Error(`lookup failed for ${ids[0].phoneNumber}`);
    }
    return found(ids);
  });
  const {log, warnings} = recordingLog();
  const owners = await lookupPhoneOwners({auth, phones: phones(700), log});
  assert.equal(calls.length, 7);
  assert.equal(owners.length, 500);
  const matched = new Set(owners.map((o) => o.phone));
  assert.ok(!matched.has(phone(100)) && !matched.has(phone(199)));
  assert.ok(!matched.has(phone(500)) && !matched.has(phone(599)));
  assert.ok(matched.has(phone(200)) && matched.has(phone(699)));
  assert.equal(warnings.length, 1);
  assert.deepEqual(warnings[0][1], {failed: 2, batches: 7});
  assert.ok(!JSON.stringify(warnings).includes("+1415"),
      "a warning must never carry a phone number");
});

test("no numbers means no lookups", async () => {
  const {auth, calls} = fakeAuth(found);
  const owners = await lookupPhoneOwners({
    auth, phones: [], log: recordingLog().log,
  });
  assert.deepEqual(owners, []);
  assert.equal(calls.length, 0);
});

const {validateDisplayName} = require("./social");

test("validateDisplayName trims and keeps ordinary names", () => {
  assert.equal(validateDisplayName("  Lorenzo Orozco "), "Lorenzo Orozco");
  assert.equal(validateDisplayName("🍻🍻"), "🍻🍻");
  assert.equal(validateDisplayName("a".repeat(30)), "a".repeat(30));
});

test("validateDisplayName returns null for empty or non-string input", () => {
  assert.equal(validateDisplayName("   "), null);
  assert.equal(validateDisplayName(""), null);
  assert.equal(validateDisplayName(undefined), null);
});

test("validateDisplayName rejects long, control and moderated names", () => {
  assert.throws(
      () => validateDisplayName("a".repeat(31)),
      (e) => e.code === "invalid-argument" &&
        e.message === "Names can be up to 30 characters.",
  );
  for (const bad of ["a\u0007b", "line\nbreak", "Big Shit Lord"]) {
    assert.throws(
        () => validateDisplayName(bad),
        (e) => e.code === "invalid-argument" &&
          e.message === "Try a different name.",
        bad,
    );
  }
});

test("validateDisplayName rejects invisible and spoofing characters", () => {
  const bad = ["a\u202eb", "a\u2028b", "a\u2029b", "\u200b", "a\u200bb",
    "a\u00adb", "a\u061cb", "a\u200eb", "a\u2060b", "a\u2066b", "a\ufeffb",
    "\u3164", " \u3164 "];
  for (const name of bad) {
    assert.throws(
        () => validateDisplayName(name),
        (e) => e.code === "invalid-argument" &&
          e.message === "Try a different name.",
        JSON.stringify(name),
    );
  }
  assert.equal(validateDisplayName("👨‍👩‍👧"), "👨‍👩‍👧");
});

test("validateDisplayName catches folded, reserved and non-string names", () => {
  for (const name of ["ｓｈｉｔ", "Admin", "SipTrack", 123, {}, true]) {
    assert.throws(
        () => validateDisplayName(name),
        (e) => e.code === "invalid-argument" &&
          e.message === "Try a different name.",
        String(name),
    );
  }
  assert.equal(validateDisplayName(null), null);
});

const {
  notifyFromPushTokens, sendFriendRequest, respondToFriendRequest,
  removeFriend, blockUser,
} = require("./social");
const {memoryDb} = require("./testing/memory-db");

const TOKEN = "ab".repeat(32);
const PROFILES = {
  "public_profiles/A": {username: "alice"},
  "public_profiles/B": {username: "bobby"},
};

/**
 * A notifier that records its calls and what the store held at each.
 * @param {object} db the fake Firestore
 * @return {object} {calls, rows, notify}: each call's arguments, the inbox
 *     row ids at that moment, and the notifier
 */
function recordingNotify(db) {
  const calls = [];
  const rows = [];
  return {
    calls,
    rows,
    notify: async (...args) => {
      calls.push(args);
      rows.push([...db.store.keys()].filter((k) => k.startsWith("activity/")));
    },
  };
}

/**
 * Wraps a fake Firestore so every write into the activity inbox fails.
 * @param {object} db the fake Firestore
 * @return {object} the wrapped Firestore
 */
function failingActivity(db) {
  return {
    ...db,
    collection: (name) => {
      if (name === "activity") throw new Error("inbox down");
      return db.collection(name);
    },
  };
}

test("friend pushes add kind, badge and the accepted row only for activity phones", async () => {
  const db = memoryDb({
    "push_tokens/B": {
      token: TOKEN, environment: "production", features: ["activity"],
    },
    "push_tokens/C": {token: TOKEN, environment: "production"},
    "friend_requests/A_B": {from: "A", to: "B", created_at: 5},
    "activity/B/items/a_A": {
      kind: "accepted", at: 6, opened: false, from: "A", from_name: "alice",
    },
  });
  const sent = [];
  const notify = notifyFromPushTokens({
    db, send: async (environment, token, payload) => {
      sent.push(payload);
      return {status: 200, reason: ""};
    },
  });
  const body = (text) => ({alert: {body: text}, sound: "default"});
  await notify("B", "request", "alice");
  await notify("B", "accepted", "alice", "A");
  await notify("C", "request", "alice");
  await notify("C", "accepted", "alice", "A");
  assert.deepEqual(sent, [
    {
      aps: {...body("@alice sent you a friend request"), badge: 2},
      route: "friends", username: "alice", kind: "request",
    },
    {
      aps: {...body("@alice accepted your friend request"), badge: 2},
      route: "friends", username: "alice", kind: "accepted", item: "a_A",
    },
    {
      aps: body("@alice sent you a friend request"),
      route: "friends", username: "alice",
    },
    {
      aps: body("@alice accepted your friend request"),
      route: "friends", username: "alice",
    },
  ]);
});

test("a request push to an activity phone counts the new request", async () => {
  const db = memoryDb({
    "push_tokens/B": {
      token: TOKEN, environment: "production", features: ["activity"],
    },
    "friend_requests/A_B": {from: "A", to: "B", created_at: 5},
  });
  const sent = [];
  await notifyFromPushTokens({
    db, send: async (environment, token, payload) => {
      sent.push(payload);
      return {status: 200, reason: ""};
    },
  })("B", "request", "alice");
  assert.deepEqual(sent, [{
    aps: {
      alert: {body: "@alice sent you a friend request"},
      sound: "default",
      badge: 1,
    },
    route: "friends", username: "alice", kind: "request",
  }]);
});

test("a push goes out without a badge when counting fails", async (t) => {
  t.mock.method(console, "error", () => {});
  const db = memoryDb({
    "push_tokens/B": {
      token: TOKEN, environment: "production", features: ["activity"],
    },
  });
  const broken = {
    ...db,
    collection: (name) => {
      if (name === "activity") throw new Error("down");
      return db.collection(name);
    },
  };
  const sent = [];
  await notifyFromPushTokens({
    db: broken, send: async (environment, token, payload) => {
      sent.push(payload);
      return {status: 200, reason: ""};
    },
  })("B", "request", "alice");
  assert.deepEqual(sent, [{
    aps: {
      alert: {body: "@alice sent you a friend request"}, sound: "default",
    },
    route: "friends", username: "alice", kind: "request",
  }]);
});

test("a mutual request writes the accepted row before the push", async () => {
  const db = memoryDb({
    ...PROFILES,
    "friend_requests/B_A": {from: "B", to: "A", created_at: 1},
  });
  const {calls, rows, notify} = recordingNotify(db);
  const result = await sendFriendRequest({
    db, uid: "A", data: {toUid: "B"}, notify, now: 1000,
  });
  assert.deepEqual(result, {status: "friends"});
  assert.deepEqual(calls, [["B", "accepted", "alice", "A"]]);
  assert.deepEqual(rows, [["activity/B/items/a_A", "activity/A/items/f_B"]]);
  assert.equal(db.store.get("activity/A/items/f_B").from_name, "bobby");
  const row = db.store.get("activity/B/items/a_A");
  assert.equal(row.kind, "accepted");
  assert.equal(row.from_name, "alice");
  assert.equal(row.at, 1000);
});

test("a fresh request writes no row and keeps the 3-argument push", async () => {
  const db = memoryDb({...PROFILES});
  const {calls, notify} = recordingNotify(db);
  await sendFriendRequest({db, uid: "A", data: {toUid: "B"}, notify});
  assert.deepEqual(calls, [["B", "request", "alice"]]);
  assert.deepEqual([...db.store.keys()].filter((k) =>
    k.startsWith("activity/")), []);
});

test("accepting a request writes the accepted row before the push", async () => {
  const db = memoryDb({
    ...PROFILES,
    "friend_requests/A_B": {from: "A", to: "B", created_at: 1},
  });
  const {calls, rows, notify} = recordingNotify(db);
  const result = await respondToFriendRequest({
    db, uid: "B", data: {fromUid: "A", accept: true}, notify, now: 2000,
  });
  assert.deepEqual(result, {status: "friends"});
  assert.deepEqual(calls, [["A", "accepted", "bobby", "B"]]);
  assert.deepEqual(rows, [["activity/A/items/a_B", "activity/B/items/f_A"]]);
  assert.equal(db.store.get("activity/B/items/f_A").from_name, "alice");
  assert.equal(db.store.get("activity/A/items/a_B").from_name, "bobby");
});

test("a failing inbox write never stops the friendship or its push", async (t) => {
  const errors = t.mock.method(console, "error", () => {});
  const mutual = memoryDb({
    ...PROFILES,
    "friend_requests/B_A": {from: "B", to: "A", created_at: 1},
  });
  const first = recordingNotify(mutual);
  await sendFriendRequest({
    db: failingActivity(mutual), uid: "A", data: {toUid: "B"},
    notify: first.notify,
  });
  assert.deepEqual(first.calls, [["B", "accepted", "alice", "A"]]);
  assert.equal(mutual.store.has("friendships/A/friends/B"), true);

  const accepted = memoryDb({
    ...PROFILES,
    "friend_requests/A_B": {from: "A", to: "B", created_at: 1},
  });
  const second = recordingNotify(accepted);
  await respondToFriendRequest({
    db: failingActivity(accepted), uid: "B",
    data: {fromUid: "A", accept: true}, notify: second.notify,
  });
  assert.deepEqual(second.calls, [["A", "accepted", "bobby", "B"]]);
  assert.equal(accepted.store.has("friendships/B/friends/A"), true);
  assert.equal(errors.mock.callCount(), 2);
});

test("unfriending removes the accepted rows both ways", async () => {
  const db = memoryDb({
    "friendships/A/friends/B": {since: 1},
    "friendships/B/friends/A": {since: 1},
    "activity/A/items/a_B": {kind: "accepted", from: "B"},
    "activity/B/items/a_A": {kind: "accepted", from: "A"},
    "activity/B/items/a_C": {kind: "accepted", from: "C"},
  });
  await removeFriend({db, uid: "A", data: {friendUid: "B"}});
  assert.deepEqual([...db.store.keys()], ["activity/B/items/a_C"]);
});

test("a failing row delete never undoes an unfriend", async (t) => {
  const errors = t.mock.method(console, "error", () => {});
  const db = memoryDb({
    "friendships/A/friends/B": {since: 1},
    "friendships/B/friends/A": {since: 1},
  });
  const result = await removeFriend({
    db: failingActivity(db), uid: "A", data: {friendUid: "B"},
  });
  assert.deepEqual(result, {status: "removed"});
  assert.equal(db.store.size, 0);
  assert.equal(errors.mock.callCount(), 1);
});

test("a block clears what each side holds from the other", async () => {
  const db = memoryDb({
    "activity/A/items/a_B": {kind: "accepted", from: "B"},
    "activity/A/items/c_1": {kind: "comment", from: "B"},
    "activity/B/items/p_1": {kind: "reaction", owner: "A", thread: "A_1_p"},
    "activity/B/items/a_C": {kind: "accepted", from: "C"},
  });
  const result = await blockUser({db, uid: "A", data: {targetUid: "B"}});
  assert.deepEqual(result, {status: "blocked"});
  const rows = [...db.store.keys()].filter((k) => k.startsWith("activity/"));
  assert.deepEqual(rows, ["activity/B/items/a_C"]);
  assert.equal(db.store.get("blocks/A/blocked/B").uid, "B");
});

test("a failing row cleanup never undoes a block", async (t) => {
  const errors = t.mock.method(console, "error", () => {});
  const db = memoryDb({"friendships/A/friends/B": {since: 1}});
  const result = await blockUser({
    db: failingActivity(db), uid: "A", data: {targetUid: "B"},
  });
  assert.deepEqual(result, {status: "blocked"});
  assert.equal(db.store.has("friendships/A/friends/B"), false);
  assert.equal(db.store.has("blocks/A/blocked/B"), true);
  assert.equal(errors.mock.callCount(), 1);
});
