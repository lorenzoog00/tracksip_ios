const {test} = require("node:test");
const assert = require("node:assert/strict");

// Requiring interactions pulls in firebase-admin only for Timestamp.
const {threadKey, nightKey} = require("./interactions");

test("threadKey: the night's own key without a photo", () => {
  assert.equal(threadKey("alice", 1700, undefined), nightKey("alice", 1700));
  assert.equal(threadKey("alice", 1700, null), "alice_1700");
  assert.equal(threadKey("alice", 1700), "alice_1700");
});

test("threadKey: three parts with a photo", () => {
  assert.equal(threadKey("alice", 1700, "p1"), "alice_1700_p1");
});
