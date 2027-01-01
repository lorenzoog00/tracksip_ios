const {test} = require("node:test");
const assert = require("node:assert/strict");
const {
  isNewNight, notifyFriendsOfNight, FRESH_MS, COOLDOWN_MS,
} = require("./night-start");
const {memoryDb} = require("./testing/memory-db");
const {Timestamp} = require("firebase-admin/firestore");

const NOW = 1764000000000;
const SHOWN = {
  started_at: NOW, expires_at: Timestamp.fromMillis(NOW + 3600000),
};
const night = (overrides = {}) => ({
  started_at: NOW - 60000, last_drink_at: NOW - 60000, ...overrides,
});

test("a night written for the first time is new", () => {
  assert.equal(isNewNight(undefined, night(), NOW), NOW - 60000);
});

test("a night replacing a different one is new", () => {
  const ended = night({started_at: NOW - 86400000, ended_at: NOW - 80000000});
  assert.equal(isNewNight(ended, night(), NOW), NOW - 60000);
  assert.equal(isNewNight(night({started_at: NOW - 120000}), night(), NOW),
      NOW - 60000);
});

test("another drink on the same night is not new", () => {
  const before = night();
  const after = night({last_drink_at: NOW, drinks: [{name: "Beer"}]});
  assert.equal(isNewNight(before, after, NOW), null);
});

test("a deleted, ended or malformed night is not new", () => {
  assert.equal(isNewNight(night(), undefined, NOW), null);
  assert.equal(isNewNight(undefined, night({ended_at: NOW}), NOW), null);
  for (const started of [undefined, null, "1764000000000", NaN, Infinity]) {
    assert.equal(isNewNight(undefined, night({started_at: started}), NOW),
        null, String(started));
  }
});

test("the backend ending an idle night is not a new night", () => {
  // night-end.js sets ended_at and expires_at on the open night; whether or
  // not the night is still fresh, that must not tell friends it started.
  const open = night({started_at: NOW - 3600000});
  const ended = {...open, ended_at: NOW - 60000, expires_at: NOW + 86400000};
  assert.equal(isNewNight(open, ended, NOW), null);
});

test("a night that began over six hours ago is not new", () => {
  assert.equal(FRESH_MS, 6 * 3600000);
  assert.equal(isNewNight(undefined, night({started_at: NOW - FRESH_MS}), NOW),
      NOW - FRESH_MS);
  assert.equal(
      isNewNight(undefined, night({started_at: NOW - FRESH_MS - 1}), NOW),
      null);
});

test("the cooldown is twelve hours", () => {
  assert.equal(COOLDOWN_MS, 12 * 3600000);
});

test("friends keep the night in their bell, and older apps get today's push",
    async () => {
      const phone = (token, features) =>
        ({token, environment: "production", features});
      const db = memoryDb({
        "public_profiles/A": {username: "alpha"},
        "shared_nights/A": SHOWN,
        "friendships/A/friends/new": {since: 1},
        "friendships/A/friends/old": {since: 1},
        "friendships/A/friends/off": {since: 1},
        "friendships/A/friends/quiet": {since: 1},
        "push_tokens/new": phone("n", ["nights", "activity", "inbox"]),
        "push_tokens/old": phone("o", ["nights", "activity"]),
        "push_tokens/off": phone("x", ["nights", "activity", "inbox"]),
        "notification_prefs/off": {friend_nights: false},
      });
      const sent = {};
      const outcome = await notifyFriendsOfNight({
        db, uid: "A", startedAt: NOW, now: NOW,
        send: async (_, token, payload) => {
          sent[token] = payload;
          return {status: 200};
        },
      });
      assert.deepEqual(outcome, {sent: 2, skipped: null});
      assert.deepEqual(sent.n, {
        aps: {
          "alert": {"loc-key": "push.night", "loc-args": ["alpha"]},
          "sound": "default", "thread-id": `A_${NOW}`, "badge": 1,
        },
        route: "night", username: "alpha", item: `n_A_${NOW}`,
        owner: "A", started_at: NOW,
      });
      assert.deepEqual(sent.o, {
        aps: {
          "alert": {body: "@alpha started a night"},
          "sound": "default", "thread-id": `A_${NOW}`,
        },
        route: "thread", owner: "A", started_at: NOW,
      });
      const rows = [...db.store.keys()]
          .filter((key) => key.startsWith("activity/")).sort();
      // "quiet" never allowed notifications: the bell is all they have.
      assert.deepEqual(rows, [
        `activity/new/items/n_A_${NOW}`, `activity/quiet/items/n_A_${NOW}`,
      ]);
    });

test("a night hidden before or while friends are told leaves no row",
    async () => {
      const seed = {
        "public_profiles/A": {username: "alpha"},
        "friendships/A/friends/B": {since: 1},
        "push_tokens/B": {
          token: "b", environment: "production", features: ["nights", "inbox"],
        },
      };
      const rows = (db) => [...db.store.keys()]
          .filter((key) => key.startsWith("activity/"));
      const before = memoryDb(seed);
      const send = async () => ({status: 200});
      const tell = (db, send) => notifyFriendsOfNight(
          {db, uid: "A", startedAt: NOW, now: NOW, send});
      assert.deepEqual(await tell(before, send), {sent: 0, skipped: "gone"});
      assert.deepEqual(rows(before), []);
      // Shown again, it still has its one push to send.
      assert.equal(before.store.has("night_start_pushes/A"), false);

      const during = memoryDb({...seed, "shared_nights/A": SHOWN});
      let had = [];
      await tell(during, async () => {
        had = rows(during);
        during.store.delete("shared_nights/A");
        return {status: 200};
      });
      assert.deepEqual(had, [`activity/B/items/n_A_${NOW}`]);
      assert.deepEqual(rows(during), []);
    });
