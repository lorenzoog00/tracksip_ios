const {test} = require("node:test");
const assert = require("node:assert/strict");
const {createHash} = require("node:crypto");
const {isDigestToken, lastWholeDay, ownerDigest} = require("./owner-digest");
const {reserveQuota} = require("./report-policy");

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

test("counts accounts, nights, AI calls, reports and photos", async () => {
  const digest = await ownerDigest({
    now: NOW,
    auth: fakeAuth([
      account("2026-10-01T12:00:00Z", "2026-12-26T13:00:00Z"), // old, active
      account("2026-10-01T12:00:00Z", "2026-11-01T12:00:00Z"), // old, gone
      account("2026-12-02T12:00:00Z", "2026-12-02T12:00:00Z"), // this month
      account("2026-12-19T06:00:00Z"), // the week's first second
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
      night_events: [
        {started_at: Date.parse("2026-11-20T03:00:00Z")}, // last month
        {started_at: Date.parse("2026-12-01T06:00:00Z")}, // the month's first
        {started_at: Date.parse("2026-12-19T05:59:59Z")}, // just over a week
        {started_at: Date.parse("2026-12-19T06:00:00Z")}, // the week's first
        {started_at: Date.parse("2026-12-26T05:59:59Z")}, // late yesterday
        {started_at: Date.parse("2026-12-26T06:00:00Z")}, // today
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
      activeLast7Days: 4,
    },
    nights: {total: 5, yesterday: 1, last7Days: 2, thisMonth: 4},
    ai: {month: "2026-12", calls: 1500, estimatedCostMxn: 16.5},
    reports: {total: 3, yesterday: 1},
    photosPending: 1,
  });
});

test("an empty app is zeros, not an error", async () => {
  const digest = await ownerDigest({
    now: NOW, auth: fakeAuth([]), db: fakeDb({}),
  });
  assert.equal(digest.users.total, 0);
  assert.equal(digest.nights.total, 0);
  assert.deepEqual(digest.ai, {month: "2026-12", calls: 0, estimatedCostMxn: 0});
});

test("the AI month is the ledger's, also on the last evening", async () => {
  // 20:00 on 31 December in Mexico City; reserveQuota already files in January.
  const now = Date.parse("2027-01-01T02:00:00Z");
  const {ai} = await ownerDigest({
    now,
    auth: fakeAuth([]),
    db: fakeDb({report_usage: [
      reserveQuota({}, "night", true, now), {month: "2026-12", total: 9},
    ]}),
  });
  assert.equal(ai.month, "2027-01");
  assert.equal(ai.calls, 1);
});

// The timeout is for an endpoint that never answers, which would hang the run.
test("the endpoint answers the right token and nobody else", {
  timeout: 10000,
}, async () => {
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-digest";
  process.env.DIGEST_TOKEN_SHA256 = HASH;
  // Before index.js loads, so that it takes these and not the real ones.
  require("firebase-admin/firestore").getFirestore = () => fakeDb({});
  require("firebase-admin/auth").getAuth = () =>
    fakeAuth([account("2026-10-01T12:00:00Z")]);
  const {ownerDigest: endpoint} = require("./index.js");
  const ask = (authorization) => new Promise((resolve) => {
    const headers = {authorization};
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
  for (const header of [undefined, "Bearer wrong", `Bearer ${HASH}`]) {
    assert.deepEqual(
        await ask(header), {status: 401, body: {error: "unauthorized"}});
  }
  const answer = await ask(`Bearer ${TOKEN}`);
  assert.equal(answer.status, 200);
  assert.equal(answer.body.users.total, 1);
});
