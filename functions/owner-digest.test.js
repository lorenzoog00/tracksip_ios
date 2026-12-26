const {test} = require("node:test");
const assert = require("node:assert/strict");
const {createHash} = require("node:crypto");
const {isDigestToken, lastWholeDay, ownerDigest} = require("./owner-digest");

const TOKEN = "a".repeat(64);
const HASH = createHash("sha256").update(TOKEN).digest("hex");
// 08:00 on 26 December in Mexico City.
const NOW = Date.parse("2026-12-26T14:00:00Z");

test("only the exact token gets in", () => {
  assert.equal(isDigestToken(`Bearer ${TOKEN}`, HASH), true);
  for (const header of [
    undefined, "", TOKEN, "Bearer ", `Bearer ${TOKEN}b`, `Basic ${TOKEN}`,
    // The hash is public: sending it must not work.
    `Bearer ${HASH}`,
  ]) {
    assert.equal(isDigestToken(header, HASH), false, String(header));
  }
});

test("with no hash configured nobody gets in", () => {
  const ofNothing = createHash("sha256").update("").digest("hex");
  for (const hash of [undefined, "", "abc", HASH.toUpperCase()]) {
    assert.equal(isDigestToken(`Bearer ${TOKEN}`, hash), false);
  }
  assert.equal(isDigestToken("Bearer ", ofNothing), false);
});

test("yesterday is the owner's day, not the UTC one", () => {
  const morning = lastWholeDay(NOW);
  assert.equal(morning.day, "2026-12-25");
  assert.equal(new Date(morning.from).toISOString(), "2026-12-25T06:00:00.000Z");
  assert.equal(new Date(morning.to).toISOString(), "2026-12-26T06:00:00.000Z");
  // 20:00 on the 26th in Mexico City is already the 27th in UTC.
  assert.equal(
      lastWholeDay(Date.parse("2026-12-27T02:00:00Z")).day, "2026-12-25");
});

test("on the 1st, the month is still the one yesterday belongs to", () => {
  const first = lastWholeDay(Date.parse("2027-01-01T14:00:00Z"));
  assert.equal(first.day, "2026-12-31");
  assert.equal(
      new Date(first.monthFrom).toISOString(), "2026-12-01T06:00:00.000Z");
});

/**
 * Firebase Auth with these accounts, two to a page.
 * @param {Array<object>} metadata one per account
 * @return {object}
 */
function fakeAuth(metadata) {
  const users = metadata.map((entry, index) => ({
    uid: `uid-${index}`, email: `person${index}@example.com`,
    phoneNumber: "+525500000000", metadata: entry,
  }));
  return {
    listUsers: async (max, token) => {
      const start = Number(token || 0);
      const next = start + 2;
      return {
        users: users.slice(start, next),
        pageToken: next < users.length ? String(next) : undefined,
      };
    },
  };
}

/**
 * Firestore holding these collections, for equality and range filters.
 * @param {object} collections name -> documents
 * @return {object}
 */
function fakeDb(collections) {
  const query = (docs) => ({
    where: (field, op, value) => query(docs.filter((doc) => ({
      "==": doc[field] === value,
      ">=": doc[field] >= value,
      "<": doc[field] < value,
    })[op])),
    select: () => query(docs),
    count: () => ({get: async () => ({data: () => ({count: docs.length})})}),
    get: async () => ({docs: docs.map((doc) => ({data: () => doc}))}),
  });
  const open = (name) => query(collections[name] || []);
  return {collection: open, collectionGroup: open};
}

const account = (created, seen) => ({
  creationTime: new Date(created).toUTCString(),
  lastSignInTime: new Date(created).toUTCString(),
  lastRefreshTime: seen ? new Date(seen).toUTCString() : null,
});

test("counts accounts, AI calls, reports and photos", async () => {
  const digest = await ownerDigest({
    now: NOW,
    auth: fakeAuth([
      account("2026-10-01T12:00:00Z", "2026-12-26T13:00:00Z"), // old, active
      account("2026-10-01T12:00:00Z", "2026-11-01T12:00:00Z"), // old, gone
      account("2026-12-02T12:00:00Z", "2026-12-02T12:00:00Z"), // this month
      account("2026-12-20T12:00:00Z"), // this week
      account("2026-12-25T06:00:00Z"), // yesterday's first second
      account("2026-12-26T05:59:59Z"), // yesterday's last second
      account("2026-12-26T06:00:00Z"), // today: tomorrow's digest
    ]),
    db: fakeDb({
      report_usage: [
        {month: "2026-12", total: 1000},
        {month: "2026-12", total: 500},
        {month: "2026-11", total: 900},
      ],
      reports: [
        {created_at: Date.parse("2026-12-01T12:00:00Z")},
        {created_at: Date.parse("2026-12-25T12:00:00Z")},
        {created_at: Date.parse("2026-12-26T12:00:00Z")},
      ],
      recovery_library: [{review: "pending"}, {review: "approved"}],
    }),
  });
  // The whole answer, so a field about a person cannot slip in unnoticed.
  assert.deepEqual(digest, {
    day: "2026-12-25",
    users: {
      total: 7, newYesterday: 2, newLast7Days: 3, newThisMonth: 4,
      activeLast7Days: 5,
    },
    ai: {month: "2026-12", calls: 1500, maxCostMxn: 16.5},
    reports: {total: 3, yesterday: 1},
    photosPending: 1,
  });
});

test("an empty app is zeros, not an error", async () => {
  const digest = await ownerDigest({
    now: NOW, auth: fakeAuth([]), db: fakeDb({}),
  });
  assert.equal(digest.users.total, 0);
  assert.deepEqual(digest.ai, {month: "2026-12", calls: 0, maxCostMxn: 0});
});

test("the endpoint refuses a caller without the token", async () => {
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-digest";
  process.env.DIGEST_TOKEN_SHA256 = HASH;
  const {ownerDigest: endpoint} = require("./index.js");
  for (const authorization of [undefined, "Bearer wrong", `Bearer ${HASH}`]) {
    const headers = {authorization};
    const answer = await new Promise((resolve) => {
      const response = {
        statusCode: 200,
        set() {},
        on() {},
        status(code) {
          this.statusCode = code;
          return this;
        },
        json(body) {
          resolve({status: this.statusCode, body});
        },
      };
      endpoint({
        method: "GET", headers, on() {},
        get: (name) => headers[name], header: (name) => headers[name],
      }, response);
    });
    assert.deepEqual(answer, {status: 401, body: {error: "unauthorized"}});
  }
});
