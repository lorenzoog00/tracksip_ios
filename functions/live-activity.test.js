const {test} = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const la = require("./live-activity");

const TOKEN = "ab".repeat(32);
const sample = (t, b, s = "Buzzed", c = "#FFA502") => ({t, b, s, c});
const request = (over = {}) => ({
  token: TOKEN,
  environment: "production",
  template: {bac: 0.05, drinkCount: 2, startedAt: 1000, quickDrinks: []},
  samples: [sample(1000, 0.05), sample(1300, 0.04), sample(1600, 0)],
  ...over,
});

test("a request without a token or curve means stop", () => {
  assert.equal(la.parseSync(request({token: null})), null);
  assert.equal(la.parseSync(request({samples: []})), null);
});

test("a valid request becomes a document that expires after the curve", () => {
  const doc = la.parseSync(request());
  assert.equal(doc.token, TOKEN);
  assert.equal(doc.samples.length, 3);
  assert.equal(doc.expiresAt, (1600 + 1200) * 1000);
});

test("bad input is rejected", () => {
  const bad = [
    {token: "not-hex"},
    {environment: "staging"},
    {template: []},
    {template: {pad: "x".repeat(4000)}},
    {samples: [sample(1000, 2)]},
    {samples: [sample(1000, 0.1, "Buzzed", "red")]},
    {samples: [sample(1300, 0.1), sample(1000, 0.05)]},
    {samples: Array.from({length: 301}, (_, i) => sample(i, 0.01))},
  ];
  for (const over of bad) {
    assert.throws(() => la.parseSync(request(over)), /invalid|Too|too|order/i);
  }
});

test("BAC is interpolated between the samples around now", () => {
  const doc = la.parseSync(request());
  const {state, final} = la.stateAt(doc, 1150);
  assert.equal(state.bac, 0.045);
  assert.equal(state.stageName, "Buzzed");
  assert.equal(state.drinkCount, 2, "the rest of the template is kept");
  assert.equal(final, false);
});

test("dates in the pushed state use Apple's 2001 epoch, as ActivityKit decodes", () => {
  const doc = la.parseSync(request());
  const now = 1150;
  const {state} = la.stateAt(doc, now);
  assert.equal(state.updatedAt, now - la.APPLE_EPOCH_OFFSET);
  const startedUnix = 1000 + la.APPLE_EPOCH_OFFSET;
  const startedApple = startedUnix - la.APPLE_EPOCH_OFFSET;
  const doc2 = la.parseSync(request({
    template: {startedAt: startedApple},
  }));
  assert.equal(
      la.stateAt(doc2, startedUnix + 30 * 60).state.elapsedMinutes, 30);
});

test("past the last sample the state is sober and final", () => {
  const doc = la.parseSync(request());
  const {state, final} = la.stateAt(doc, 2000);
  assert.equal(state.bac, 0);
  assert.equal(final, true);
});

test("the APNs payload is a Live Activity update with a stale date", () => {
  const p = la.apnsPayload({bac: 0.01}, 5000);
  assert.equal(p.aps.event, "update");
  assert.equal(p.aps.timestamp, 5000);
  assert.equal(p.aps["stale-date"], 6200);
  assert.deepEqual(p.aps["content-state"], {bac: 0.01});
});

test("the provider token is an ES256 JWT that verifies with the key", () => {
  const {privateKey, publicKey} = crypto.generateKeyPairSync("ec", {
    namedCurve: "prime256v1",
  });
  const key = privateKey.export({type: "pkcs8", format: "pem"});
  const jwt = la.apnsJwt({key, keyId: "KEY123", teamId: "TEAM", nowSeconds: 7});
  const [h, c, s] = jwt.split(".");
  assert.deepEqual(JSON.parse(Buffer.from(h, "base64url")), {
    alg: "ES256", kid: "KEY123",
  });
  assert.deepEqual(JSON.parse(Buffer.from(c, "base64url")), {
    iss: "TEAM", iat: 7,
  });
  assert.ok(crypto.verify("sha256", Buffer.from(`${h}.${c}`), {
    key: publicKey, dsaEncoding: "ieee-p1363",
  }, Buffer.from(s, "base64url")));
});

// A tiny in-memory stand-in for the slice of Firestore these use. Each write
// bumps a doc's version, its updateTime; a write conditioned on another
// version fails as Firestore's does.
// eslint-disable-next-line require-jsdoc
function fakeDb(initial = {}) {
  const docs = new Map(Object.entries(initial));
  const versions = new Map([...docs.keys()].map((id) => [id, 1]));
  const writes = [];
  const check = (id, precondition) => {
    if (!docs.has(id)) throw Object.assign(new Error("gone"), {code: 5});
    if (precondition && precondition.lastUpdateTime !== versions.get(id)) {
      throw Object.assign(new Error("changed"), {code: 9});
    }
  };
  const put = (id, v) => {
    docs.set(id, v);
    versions.set(id, (versions.get(id) || 0) + 1);
  };
  const ref = (id) => ({
    id,
    set: async (v) => put(id, v),
    update: async (fields, precondition) => {
      check(id, precondition);
      writes.push(["update", id, fields]);
      put(id, {...docs.get(id), ...fields});
    },
    delete: async (precondition) => {
      if (precondition) check(id, precondition);
      writes.push(["delete", id]);
      docs.delete(id);
      versions.delete(id);
    },
  });
  return {
    docs,
    writes,
    collection: (name) => {
      assert.equal(name, la.COLLECTION);
      return {
        doc: ref,
        get: async () => ({
          docs: [...docs.entries()].map(([id, v]) => ({
            ref: ref(id), data: () => v, updateTime: versions.get(id),
          })),
        }),
      };
    },
  };
}

const OTHER_TOKEN = "cd".repeat(32);
// What APNs was sent, by token.
const recorder = (answer = () => ({status: 200, reason: ""})) => {
  const sent = [];
  const send = async (environment, token, payload, priority) => {
    sent.push({environment, token, payload, priority});
    return answer(token);
  };
  return {sent, send};
};

test("sync stores the curve per user and clears it on stop", async () => {
  const db = fakeDb();
  await la.syncLiveActivity({db, uid: "u1", data: request()});
  assert.equal(db.docs.get("u1").token, TOKEN);
  await la.syncLiveActivity({db, uid: "u1", data: {samples: []}});
  assert.equal(db.docs.has("u1"), false);
});

test("a sync replaces the whole doc, so a new curve is pushed again",
    async () => {
      const db = fakeDb({u1: {...la.parseSync(request()), final: true,
        endedAt: 5}});
      await la.syncLiveActivity({db, uid: "u1", data: request()});
      assert.equal(db.docs.get("u1").final, undefined);
      assert.equal(db.docs.get("u1").endedAt, undefined);
    });

test("the job pushes live nights and drops dead tokens", async () => {
  const live = la.parseSync(request());
  const dead = la.parseSync(request({token: OTHER_TOKEN}));
  const db = fakeDb({live, dead});
  const {sent, send} = recorder((token) => token === TOKEN ?
    {status: 200, reason: ""} : {status: 410, reason: "Unregistered"});
  const result = await la.pushDue({db, nowMs: 1150 * 1000, send});
  assert.equal(result.sent, 1);
  assert.equal(result.removed, 1);
  assert.deepEqual([...db.docs.keys()], ["live"]);
  const pushed = sent.find((s) => s.token === TOKEN).payload.aps;
  assert.equal(pushed.event, "update");
  assert.equal(pushed["content-state"].bac, 0.045);
  assert.equal(db.docs.get("live").final, undefined);
});

test("the last push of a curve marks the doc final, and it is kept, " +
    "unpushed, for its night's end", async () => {
  const db = fakeDb({u: la.parseSync(request())});
  const first = recorder();
  await la.pushDue({db, nowMs: 1700 * 1000, send: first.send});
  assert.equal(first.sent.length, 1);
  assert.equal(first.sent[0].payload.aps["content-state"].bac, 0);
  assert.equal(db.docs.get("u").final, true);

  const later = recorder();
  const result = await la.pushDue({db, nowMs: 1800 * 1000, send: later.send});
  assert.equal(later.sent.length, 0);
  assert.deepEqual(result, {sent: 0, ended: 0, removed: 0});
  assert.ok(db.docs.has("u"));
  // Past its curve without the last push (a run missed), a doc waits too.
  const missed = fakeDb({u: la.parseSync(request())});
  const none = recorder();
  await la.pushDue({db: missed, nowMs: 9000 * 1000, send: none.send});
  assert.equal(none.sent.length, 0);
  assert.ok(missed.docs.has("u"));
});

test("a night that ended gets the end push, then its doc goes", async () => {
  for (const final of [false, true]) {
    const doc = {...la.parseSync(request()), endedAt: 1500 * 1000};
    if (final) doc.final = true;
    const db = fakeDb({u: doc});
    const {sent, send} = recorder();
    const result = await la.pushDue({db, nowMs: 1700 * 1000, send});
    assert.equal(sent.length, 1);
    const aps = sent[0].payload.aps;
    assert.equal(aps.event, "end");
    assert.equal(aps.timestamp, 1700);
    assert.equal(aps["dismissal-date"], 1700, "off the lock screen now");
    assert.equal(aps["stale-date"], undefined);
    // The final state is the full template's, as an update's would be.
    assert.deepEqual(aps["content-state"], la.stateAt(doc, 1700).state);
    assert.equal(aps["content-state"].drinkCount, 2);
    assert.deepEqual(result, {sent: 0, ended: 1, removed: 1});
    assert.equal(db.docs.size, 0);
  }
});

test("an end push APNs couldn't take now is sent again next run",
    async () => {
      for (const answer of [{status: 0, reason: "socket hang up"},
        {status: 403, reason: "InvalidProviderToken"},
        {status: 429, reason: "TooManyRequests"},
        {status: 503, reason: "ServiceUnavailable"}]) {
        const db = fakeDb({u: {...la.parseSync(request()), endedAt: 1}});
        await la.pushDue({db, nowMs: 1700 * 1000, send: async () => answer});
        assert.ok(db.docs.has("u"), answer.reason);
      }
      // An answer that will never change ends the attempts.
      for (const answer of [{status: 410, reason: "Unregistered"},
        {status: 400, reason: "BadDeviceToken"}]) {
        const db = fakeDb({u: {...la.parseSync(request()), endedAt: 1}});
        await la.pushDue({db, nowMs: 1700 * 1000, send: async () => answer});
        assert.equal(db.docs.size, 0, answer.reason);
      }
    });

test("a doc the app hasn't synced for a day goes without a push", async () => {
  const doc = la.parseSync(request());
  const nowMs = 1700 * 1000 + la.STALE_DOC_MS;
  const db = fakeDb({
    stale: {...doc, updatedAt: nowMs - la.STALE_DOC_MS},
    staleEnded: {...doc, updatedAt: 0, endedAt: 1},
    fresh: {...doc, updatedAt: nowMs - la.STALE_DOC_MS + 1, final: true},
    // Without a sync time, its curve's end stands in for it.
    old: {...doc, expiresAt: nowMs - la.STALE_DOC_MS},
  });
  const {sent, send} = recorder();
  const result = await la.pushDue({db, nowMs, send});
  assert.equal(sent.length, 0);
  assert.equal(result.removed, 3);
  assert.deepEqual([...db.docs.keys()], ["fresh"]);
});

test("a doc the app synced while its push was out is left as synced",
    async () => {
      // The app syncs a new curve (a drink after the last push) while APNs
      // takes the push that would have marked the doc final or removed it.
      for (const [doc, nowMs] of [
        [la.parseSync(request()), 1700 * 1000],
        [{...la.parseSync(request()), endedAt: 1}, 1700 * 1000],
        [la.parseSync(request({token: OTHER_TOKEN})), 1150 * 1000],
      ]) {
        const db = fakeDb({u: doc});
        let synced;
        const send = async (environment, token) => {
          await la.syncLiveActivity({db, uid: "u", data: request()});
          synced = db.docs.get("u");
          return token === TOKEN ? {status: 200} : {status: 410};
        };
        const result = await la.pushDue({db, nowMs, send});
        assert.equal(result.removed, 0);
        assert.equal(db.docs.get("u"), synced);
        assert.deepEqual(db.writes, []);
      }
    });

test("the APNs end payload ends the activity and dismisses it now", () => {
  const p = la.apnsEndPayload({bac: 0.01}, 5000);
  assert.deepEqual(p, {aps: {
    "timestamp": 5000,
    "event": "end",
    "content-state": {bac: 0.01},
    "dismissal-date": 5000,
  }});
});

test("only the doc of the night that ended is marked for its end push", () => {
  const doc = la.parseSync(request({
    template: {...request().template, eventId: "night-1"},
  }));
  const marked = [];
  const tx = {update: (ref, fields) => marked.push([ref, fields])};
  const snap = (data) => ({
    exists: data !== null, ref: "live_activities/u", data: () => data,
  });
  assert.equal(la.markNightEnded({
    tx, snap: snap(doc), eventId: "night-1", endedAtMs: 42,
  }), true);
  assert.deepEqual(marked, [["live_activities/u", {endedAt: 42}]]);
  // Another night's activity, an activity without its night, or none.
  for (const other of [doc, la.parseSync(request()), null]) {
    marked.length = 0;
    assert.equal(la.markNightEnded({
      tx, snap: snap(other), eventId: "night-2", endedAtMs: 42,
    }), false);
    assert.deepEqual(marked, []);
  }
});

test("retries only what APNs may take later", () => {
  assert.equal(la.mayRetry({status: 0}), true);
  assert.equal(la.mayRetry({status: 403}), true);
  assert.equal(la.mayRetry({status: 429}), true);
  assert.equal(la.mayRetry({status: 500}), true);
  assert.equal(la.mayRetry({status: 503}), true);
  assert.equal(la.mayRetry({status: 200}), false);
  assert.equal(la.mayRetry({status: 400}), false);
  assert.equal(la.mayRetry({status: 410}), false);
});

test("apnsHeaders defaults to a live activity push", () => {
  const h = la.apnsHeaders({jwt: "J", topic: "com.x", token: "ab"});
  assert.equal(h["apns-push-type"], "liveactivity");
  assert.equal(h[":path"], "/3/device/ab");
  assert.equal(h.authorization, "bearer J");
  assert.equal(h["apns-topic"], "com.x");
});

test("apnsHeaders honours an alert push type", () => {
  const h = la.apnsHeaders({
    jwt: "J", topic: "com.x", token: "ab", pushType: "alert",
  });
  assert.equal(h["apns-push-type"], "alert");
});

test("parseSync and validatePushToken share token rules", () => {
  assert.doesNotThrow(() => la.validatePushToken(TOKEN, "sandbox"));
  assert.throws(() => la.validatePushToken("zz", "sandbox"), /token/i);
  assert.throws(() => la.validatePushToken(TOKEN, "staging"), /environment/i);
});

test("a night's curve goes out unhurried, so it is never throttled, and one " +
    "run in three goes out urgently", async () => {
  // Minute 22 of the hour, then minute 31: the job runs every five minutes.
  const calm = recorder();
  await la.pushDue({db: fakeDb({u: la.parseSync(request())}),
    nowMs: 1320 * 1000, send: calm.send});
  assert.equal(calm.sent.length, 1);
  assert.equal(calm.sent[0].priority, "5");

  const urgent = recorder();
  await la.pushDue({db: fakeDb({u: la.parseSync(request())}),
    nowMs: 1860 * 1000, send: urgent.send});
  assert.equal(urgent.sent.length, 1);
  assert.equal(urgent.sent[0].priority, "10");
});

test("the push that takes an ended night off the lock screen is urgent, " +
    "whenever it falls", async () => {
  // Minute 22: a run whose updates go out unhurried.
  const db = fakeDb({u: {...la.parseSync(request()), endedAt: 1000}});
  const r = recorder();
  await la.pushDue({db, nowMs: 1320 * 1000, send: r.send});
  const sent = r.sent;

  assert.equal(sent.length, 1);
  assert.equal(sent[0].payload.aps.event, "end");
  assert.equal(sent[0].priority, "10");
});

test("exactly one run in three is urgent, whatever minute the job runs on",
    async () => {
      for (const offset of [0, 1, 2, 3, 4]) {
        const urgent = [...Array(12).keys()]
            .map((i) => la.isUrgentRun((offset + i * 5) * 60))
            .filter(Boolean).length;
        // Twelve runs is an hour: four urgent pushes, one every fifteen minutes.
        assert.equal(urgent, 4, `offset ${offset}`);
      }
      assert.equal(la.isUrgentRun(14 * 60), false);
      assert.equal(la.isUrgentRun(15 * 60), true);
      assert.equal(la.isUrgentRun(19 * 60), true);
      assert.equal(la.isUrgentRun(20 * 60), false);
    });

test("a card is refreshed urgently within the time its value stays good for",
    () => {
      // Every unhurried push held by the system still leaves the card current.
      assert.ok(15 * 60 < la.STALE_AFTER_SECONDS);
    });
