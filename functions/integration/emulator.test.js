const {test, before, after, beforeEach} = require("node:test");
const assert = require("node:assert/strict");
const {readFileSync} = require("node:fs");
const {execFileSync} = require("node:child_process");
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require("@firebase/rules-unit-testing");
const {
  doc,
  setDoc,
  getDoc,
  deleteDoc,
  updateDoc,
  Timestamp,
  collection,
  query,
  where,
  orderBy,
  limit,
  getDocs,
  serverTimestamp,
} = require("firebase/firestore");
const {initializeApp, deleteApp} = require("firebase-admin/app");
const {getFirestore} = require("firebase-admin/firestore");
const {generateReport} = require("../report-service");
const {lookupDrink} = require("../drink-lookup");
const {deleteAccount} = require("../accounts");
const {completeLibraryPhoto} = require("../recovery/image");
const {ownerDigest} = require("../owner-digest");
let env;
let app;
let db;
before(async () => {
  assert.ok(
      process.env.FIRESTORE_EMULATOR_HOST,
      "Use test:emulator, never a live project",
  );
  env = await initializeTestEnvironment({
    projectId: "demo-siptrack",
    firestore: {
      rules: process.env.SIPTRACK_RULES_BASELINE ?
        execFileSync("git", ["show", "a1bf092:firestore.rules"], {encoding: "utf8"}) :
        readFileSync("../firestore.rules", "utf8"),
    },
  });
  app = initializeApp({projectId: "demo-siptrack"});
  db = getFirestore(app);
});
after(async () => {
  await env.cleanup();
  await deleteApp(app);
});
beforeEach(async () => {
  await env.clearFirestore();
});

// The exact document shapes FirebaseManager pushes, field for field. The
// rules validate types and reject unknown keys, so if a rule edit breaks one
// of these, iOS sync breaks silently — hence they are asserted to succeed.
const EVENT = {started_at: 1, driving_mode: false, created_at: 1};
const PROFILE = {weight_kg: 70, sex: "Male", onboarding_complete: true};
const ENTRY = {
  event_id: "e1", drink_type_id: "beer", timestamp_ms: 1, quantity: 1,
};
const DRINK_TYPE = {
  name: "Beer", alcohol_percent: 5, volume_ml: 330,
  calories_per_serving: 140, is_preset: false, icon: "beer",
};
const CHALLENGE = {
  type: "dry_days", target: 5, start_date: 1,
  end_date: 2, created_at: 1, completed: false,
};

test("owner can sync ordinary data but cannot forge reports, Pro or quotas", async () => {
  const client = env.authenticatedContext("alice").firestore();
  await assertSucceeds(
      setDoc(doc(client, "users/alice/night_events/a"), EVENT),
  );
  await assertSucceeds(
      setDoc(doc(client, "users/alice/profiles/alice"), PROFILE),
  );
  await assertFails(
      updateDoc(doc(client, "users/alice/night_events/a"), {
        ai_report_requested: true,
      }),
  );
  await assertFails(
      updateDoc(doc(client, "users/alice/profiles/alice"), {
        subscription_tier: "pro",
      }),
  );
  for (const path of [
    "users/alice/report_usage/current",
    "users/alice/report_jobs/a",
    "users/alice/ai_coach_reports/a",
    "users/alice/night_recoveries/a",
    "purchase_owners/a",
  ]) {
    await assertFails(setDoc(doc(client, path), {report: "forged", total: 0}));
  }
  await assertFails(getDoc(doc(client, "users/bob/night_events/a")));
  await assertFails(deleteDoc(doc(client, "users/alice")));
});

test("deletion marker blocks owner writes and cannot be removed by client", async () => {
  await db.doc("account_deletions/alice").set({startedAt: 1});
  const client = env.authenticatedContext("alice").firestore();
  // A fully valid entry, so this proves the tombstone is what blocks it.
  await assertFails(
      setDoc(doc(client, "users/alice/drink_entries/a"), ENTRY),
  );
  await assertFails(deleteDoc(doc(client, "account_deletions/alice")));
});

test("every shape the iOS client pushes is accepted", async () => {
  const client = env.authenticatedContext("alice").firestore();
  for (const [path, body] of [
    ["users/alice/night_events/a", EVENT],
    ["users/alice/profiles/alice", PROFILE],
    ["users/alice/drink_entries/a", ENTRY],
    ["users/alice/drink_types/a", DRINK_TYPE],
    ["users/alice/challenges/a", CHALLENGE],
  ]) {
    await assertSucceeds(setDoc(doc(client, path), body));
  }
  // Optional fields are optional: present-and-typed also passes.
  await assertSucceeds(setDoc(doc(client, "users/alice/night_events/b"), {
    ...EVENT, name: "Friday", ended_at: 2, bac_limit: 0.05, notes: "fun",
    stomach_state: "snack", stomach_at: 1, target_bac: 0.06,
    water: [{id: "w1", at: 1, ml: 250}], food: [{id: "f1", at: 1, type: "fullMeal"}],
  }));
  await assertSucceeds(setDoc(doc(client, "users/alice/profiles/alice"), {
    ...PROFILE, height_cm: 180, age: 30, birth_year: 1996, country_code: "MX",
    favorite_drink_ids: ["beer"], ai_reports_enabled: true,
  }));
  // The photo settings, on create and then on update.
  await assertSucceeds(setDoc(doc(client, "users/alice/profiles/photos"), {
    ...PROFILE, show_bac_on_photos: false, photo_posts_notice_seen: true,
  }));
  await assertSucceeds(updateDoc(doc(client, "users/alice/profiles/photos"), {
    show_bac_on_photos: true, photo_posts_notice_seen: false,
  }));
});

test("wrong types and unknown fields are rejected, not silently stored", async () => {
  const client = env.authenticatedContext("alice").firestore();
  for (const body of [
    {...EVENT, started_at: "yesterday"}, // number field as string
    {...EVENT, driving_mode: "yes"}, // bool field as string
    {...EVENT, notes: "x".repeat(4001)}, // past the text cap
    {...EVENT, ai_report: "forged"}, // backend-only field
    {...EVENT, extra: 1}, // unknown field
    {...EVENT, stomach_state: "full"}, // not a stomach state
    {...EVENT, water: "lots"}, // a list field as string
    {started_at: 1}, // required fields missing
  ]) {
    await assertFails(setDoc(doc(client, "users/alice/night_events/c"), body));
  }
  for (const body of [
    {...ENTRY, quantity: -1},
    {...ENTRY, quantity: "many"},
    {...ENTRY, comment: "x".repeat(2001)},
    {...ENTRY, event_id: 7},
  ]) {
    await assertFails(setDoc(doc(client, "users/alice/drink_entries/c"), body));
  }
  await assertFails(setDoc(doc(client, "users/alice/drink_types/c"), {
    ...DRINK_TYPE, is_preset: "no",
  }));
  await assertFails(setDoc(doc(client, "users/alice/challenges/c"), {
    ...CHALLENGE, target: "five",
  }));
  await assertFails(setDoc(doc(client, "users/alice/profiles/alice"), {
    ...PROFILE, favorite_drink_ids: "beer",
  }));
  for (const key of ["show_bac_on_photos", "photo_posts_notice_seen"]) {
    await assertFails(setDoc(doc(client, "users/alice/profiles/alice"), {
      ...PROFILE, [key]: "no",
    }));
  }
});

test("the app records a night's last activity but can't forge an idle end",
    async () => {
      await db.doc("users/alice/night_events/a").set(EVENT);
      const client = env.authenticatedContext("alice").firestore();
      const ref = doc(client, "users/alice/night_events/a");
      // After every log the app updates active_at alone, in ms.
      await assertSucceeds(updateDoc(ref, {active_at: 1764000000000.5}));
      await assertSucceeds(updateDoc(ref, {active_at: 1764000000001}));
      await assertFails(updateDoc(ref, {active_at: "now"}));
      await assertFails(updateDoc(ref, {active_at: null}));
      // It never creates a night with it.
      await assertFails(setDoc(doc(client, "users/alice/night_events/b"), {
        ...EVENT, active_at: 1,
      }));
      // ended_by is written only by the backend (night-end.js).
      await assertFails(updateDoc(ref, {ended_by: "idle"}));
      await assertFails(setDoc(doc(client, "users/alice/night_events/c"), {
        ...EVENT, ended_by: "idle",
      }));
      // A night the backend ended still takes the app's own merge push.
      await db.doc("users/alice/night_events/a")
          .update({ended_at: 2, ended_by: "idle"});
      await assertSucceeds(setDoc(ref, {...EVENT, ended_at: 2}, {merge: true}));
      await assertSucceeds(updateDoc(ref, {active_at: 3}));
    });

test("the spend ledger cannot be reset or deleted by its owner", async () => {
  await db.doc("users/alice/report_usage/current").set({total: 5});
  await db.doc("users/alice/report_jobs/j1").set({status: "done"});
  const client = env.authenticatedContext("alice").firestore();
  // Readable, so the app can show remaining free reports...
  await assertSucceeds(getDoc(doc(client, "users/alice/report_usage/current")));
  // ...but neither writable nor deletable, or the free quota resets itself.
  await assertFails(
      setDoc(doc(client, "users/alice/report_usage/current"), {total: 0}),
  );
  await assertFails(
      deleteDoc(doc(client, "users/alice/report_usage/current")),
  );
  await assertFails(deleteDoc(doc(client, "users/alice/report_jobs/j1")));
});

test("a signed-out client can reach nothing at all", async () => {
  const anon = env.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(anon, "users/alice/night_events/a")));
  await assertFails(setDoc(doc(anon, "users/alice/night_events/a"), EVENT));
  await assertFails(getDoc(doc(anon, "account_deletions/alice")));
});

const data = {
  kind: "night",
  id: "night1",
  payload: {drinks: [{name: "Beer", quantity: 1}]},
};
// eslint-disable-next-line require-jsdoc
async function seed() {
  await db.doc("users/alice/night_events/night1").set({started_at: 1});
}
// eslint-disable-next-line require-jsdoc
function report(generate, overrides = {}) {
  return generateReport({
    db,
    uid: "alice",
    data,
    purchase: null,
    generate,
    ...overrides,
  });
}

test("parallel duplicate requests spend once and cached result is reused", async () => {
  await seed();
  let calls = 0;
  const generate = async () => {
    calls++;
    return "TONIGHT: Arrange a sober ride.";
  };
  await Promise.all([report(generate), report(generate), report(generate)]);
  const again = await report(generate);
  assert.match(again.report, /sober ride/);
  assert.equal(calls, 1);
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).data().total,
      1,
  );
});

test("an old night report can be updated once with alcohol dose data", async () => {
  await seed();
  await report(async () => "TONIGHT: You logged one serving.");
  const vodka = {
    name: "Vodka", quantity: 1, volumeMlPerServing: 2000, abv: 40,
    grams: 631.2, standardDrinks: 631.2 / 14,
  };
  const upgraded = {data: {...data, payload: {
    drinks: [vodka],
    alcoholDose: {
      grams: vodka.grams, standardDrinks: vodka.standardDrinks,
      loggedServings: 1, missingServings: 0, otherGroups: 0, otherGrams: 0,
      largestEntry: vodka,
    },
  }}};
  let calls = 0;
  const generate = async () => {
    calls++;
    return "TONIGHT: Double-check the logged volume and strength.";
  };
  await Promise.all([report(generate, upgraded), report(generate, upgraded)]);
  const current = await report(generate, upgraded);
  assert.match(current.report, /^ALCOHOL LOGGED:/);
  assert.match(current.report, /45\.1 U\.S\. standard drinks/);
  assert.equal(calls, 1);
  assert.equal((await db.doc("users/alice/report_usage/current").get()).data().total, 2);
  const legacyAgain = await report(generate);
  assert.equal(legacyAgain.report, current.report);
});

test("the owner's digest adds up every account's ledger, nights and reports", async () => {
  const now = Date.parse("2026-12-26T14:00:00Z");
  const yesterday = Date.parse("2026-12-25T18:00:00Z");
  await Promise.all([
    db.doc("users/alice/report_usage/current").set({month: "2026-12", total: 3}),
    db.doc("users/bob/report_usage/current").set({month: "2026-12", total: 4}),
    db.doc("users/carol/report_usage/current").set({month: "2026-11", total: 9}),
    db.doc("users/alice/night_events/a").set({...EVENT, started_at: yesterday}),
    db.doc("users/bob/night_events/b").set({...EVENT, started_at: yesterday}),
    db.doc("users/bob/night_events/old").set(EVENT),
    db.doc("users/bob/night_events/today").set({...EVENT, started_at: now}),
    db.doc("reports/new").set({created_at: yesterday}),
    db.doc("reports/old").set({created_at: yesterday - 5 * 86400000}),
    db.doc("recovery_library/eggs").set({review: "pending"}),
    db.doc("recovery_library/soup").set({review: "approved"}),
  ]);
  const digest = await ownerDigest({
    db, now, auth: {listUsers: async () => ({users: []})},
  });
  assert.equal(digest.ai.calls, 7);
  assert.deepEqual(
      digest.nights, {total: 3, yesterday: 2, last7Days: 2, thisMonth: 2});
  assert.deepEqual(digest.reports, {total: 2, yesterday: 1});
  assert.equal(digest.photosPending, 1);
});

test("API failure records failure and allows bounded retry", async () => {
  await seed();
  await assert.rejects(
      report(async () => {
        throw new Error("API timeout");
      }),
      /try again/,
  );
  const jobs = await db.collection("users/alice/report_jobs").get();
  assert.equal(jobs.docs[0].data().status, "failed");
  const result = await report(async () => "TONIGHT: Report recovered.");
  assert.match(result.report, /recovered/);
  assert.equal((await jobs.docs[0].ref.get()).data().attempts, 2);
});

test("deletion during generation never recreates user report or job", async () => {
  await seed();
  let authDeleted = false;
  await assert.rejects(
      report(async () => {
        await db.doc("users/alice/night_recoveries/old").set({report: "old"});
        await deleteAccount({
          db,
          auth: {
            deleteUser: async () => {
              authDeleted = true;
            },
          },
          bucket: {
            file: () => ({delete: async () => {}}),
            deleteFiles: async () => {},
          },
          uid: "alice",
          authTime: Date.now() / 1000,
        });
        return "Late report";
      }),
      /cancelled/,
  );
  assert.equal(authDeleted, true);
  for (const collection of [
    "night_events",
    "night_recoveries",
    "report_jobs",
    "report_usage",
  ]) {
    assert.equal(
        (await db.collection(`users/alice/${collection}`).get()).empty,
        true,
    );
  }
});

test("deleting an account removes every social trace of it", async () => {
  await seed();
  const deletedFiles = [];
  const deletedPrefixes = [];
  const bucket = {
    file: (name) => ({
      delete: async (options) => deletedFiles.push({name, options}),
    }),
    deleteFiles: async (options) => deletedPrefixes.push(options.prefix),
  };
  const writes = {
    "night_photos/A/nights/1": {count: 1},
    "night_photos/A/nights/1/photos/P1": {photo_id: "P1"},
    "night_photos/B/nights/1": {count: 1},
    "night_photos/B/nights/1/photos/P2": {photo_id: "P2"},
    "night_threads/A_1_P1": {owner: "A", started_at: 1, photo_id: "P1"},
    "public_profiles/A": {username: "a"},
    "public_profiles/B": {username: "b"},
    "usernames/a": {uid: "A"},
    "usernames/b": {uid: "B"},
    "friendships/A/friends/B": {uid: "B"},
    "friendships/B/friends/A": {uid: "A"},
    "friendships/B/friends/D": {uid: "D"},
    "friend_requests/C_A": {from: "C", to: "A"},
    "friend_requests/A_E": {from: "A", to: "E"},
    "friend_requests/C_E": {from: "C", to: "E"},
    "blocks/A/blocked/F": {uid: "F"},
    "blocks/B/blocked/A": {uid: "A"},
    "blocks/B/blocked/G": {uid: "G"},
    "profile_stats/A": {nights: 1},
    "profile_stats/B": {nights: 1},
    "shared_nights/A": {x: 1},
    "shared_nights/A/ended/1": {x: 1},
    "shared_nights/B/ended/1": {x: 1},
    "push_tokens/A": {token: "t"},
    "push_tokens/B": {token: "t"},
    "notification_prefs/A": {reactions: false},
    "notification_prefs/B": {reactions: false},
    "night_start_pushes/A": {started_at: 1, sent_at: 1},
    "night_threads/A_1": {owner: "A", started_at: 1},
    "night_threads/A_1/comments/c1": {uid: "B", text: "hi"},
    "night_threads/A_1/reactions/B": {uid: "B", emoji: "beer"},
    "night_threads/B_1": {
      owner: "B", started_at: 1,
      reactions: {fire: 1, heart: 1},
      reactors: ["A", "D"],
      pushed_reactors: ["A"],
      unpushed_reactors: ["A", "D"],
      comment_count: 3,
      latest_comments: [
        {id: "c3", uid: "D", username: "dina", text: "theirs", at: 1},
        {id: "c2", uid: "A", username: "alpha", text: "mine", at: 2},
        {id: "c4", uid: "A", username: "alpha", text: "again", at: 3},
      ],
    },
    "night_threads/B_1/comments/c2":
      {uid: "A", username: "alpha", text: "mine", at: 2},
    "night_threads/B_1/comments/c3":
      {uid: "D", username: "dina", text: "theirs", at: 1},
    "night_threads/B_1/comments/c4":
      {uid: "A", username: "alpha", text: "again", at: 3},
    "night_threads/B_1/reactions/A": {uid: "A", emoji: "fire"},
    "night_threads/B_1/reactions/D": {uid: "D", emoji: "heart"},
    "night_threads/B_1/limits/A": {count: 2, last_at: 3},
    // The activity bell: A's own goes whole. In B's, the rows A caused and
    // the rows about A's photo go; the others stay.
    "activity/A": {seen_at: AdminTimestamp.fromMillis(1)},
    "activity/A/items/a_B": {kind: "accepted", from: "B"},
    "activity/A/items/c_1": {kind: "comment", from: "B", thread: "A_1_P1"},
    "activity/B/items/a_A": {kind: "accepted", from: "A"},
    "activity/B/items/c_2": {kind: "comment", from: "A", thread: "B_1_P2"},
    "activity/B/items/c_3": {kind: "reply", from: "D", thread: "A_1_P1"},
    "activity/B/items/c_4": {kind: "comment", from: "D", thread: "B_1_P2"},
    // A reacted to B's photo P2, so B's row of reactions on it names A.
    "night_threads/B_1_P2": {owner: "B", started_at: 1, photo_id: "P2"},
    "night_threads/B_1_P2/reactions/A":
      {uid: "A", username: "alpha", emoji: "beer", at: 2},
    "night_threads/B_1_P2/reactions/D":
      {uid: "D", username: "dina", emoji: "water", at: 1},
    "activity/B/items/r_B_1_P2": {
      kind: "reaction", at: 5, opened: true, thread: "B_1_P2", owner: "B",
      reactors: [
        {uid: "A", username: "alpha", emoji: "beer"},
        {uid: "D", username: "dina", emoji: "water"},
      ],
      count: 2, emojis: {beer: 1, water: 1},
    },
  };
  for (const [path, data] of Object.entries(writes)) {
    await db.doc(path).set(data);
  }
  await deleteAccount({
    db,
    auth: {deleteUser: async () => {}},
    bucket,
    uid: "A",
    authTime: Date.now() / 1000,
  });
  for (const gone of [
    "public_profiles/A", "usernames/a", "friendships/A/friends/B",
    "friendships/B/friends/A", "friend_requests/C_A", "friend_requests/A_E",
    "blocks/A/blocked/F", "blocks/B/blocked/A", "profile_stats/A",
    "shared_nights/A",
    "shared_nights/A/ended/1",
    "push_tokens/A", "notification_prefs/A", "night_start_pushes/A",
    "night_threads/A_1",
    "night_threads/A_1/comments/c1", "night_threads/A_1/reactions/B",
    "night_photos/A/nights/1", "night_photos/A/nights/1/photos/P1",
    "night_threads/A_1_P1",
    "night_threads/B_1/comments/c2", "night_threads/B_1/comments/c4",
    "night_threads/B_1/reactions/A", "night_threads/B_1/limits/A",
    "activity/A", "activity/A/items/a_B", "activity/A/items/c_1",
    "activity/B/items/a_A", "activity/B/items/c_2", "activity/B/items/c_3",
    "night_threads/B_1_P2/reactions/A",
  ]) {
    assert.equal(await exists(gone), false, gone);
  }
  // The friend's summary keeps nothing of A: not the uid, name or words.
  const friendSummary = (await db.doc("night_threads/B_1").get()).data();
  assert.deepEqual(friendSummary, {
    owner: "B", started_at: 1,
    reactions: {fire: 0, heart: 1},
    reactors: ["D"],
    pushed_reactors: [],
    unpushed_reactors: ["D"],
    comment_count: 1,
    latest_comments: [
      {id: "c3", uid: "D", username: "dina", text: "theirs", at: 1},
    ],
  });
  const flat = JSON.stringify(friendSummary);
  for (const trace of ["\"A\"", "alpha", "mine", "again"]) {
    assert.ok(!flat.includes(trace), trace);
  }
  // B's row of reactions on P2 names only D now, and is not reopened.
  assert.deepEqual((await db.doc("activity/B/items/r_B_1_P2").get()).data(), {
    kind: "reaction", at: 5, opened: true, thread: "B_1_P2", owner: "B",
    reactors: [{uid: "D", username: "dina", emoji: "water"}],
    count: 1, emojis: {water: 1},
  });
  for (const kept of [
    "public_profiles/B", "usernames/b", "friendships/B/friends/D",
    "friend_requests/C_E", "blocks/B/blocked/G", "push_tokens/B",
    "notification_prefs/B", "night_threads/B_1",
    "night_threads/B_1/comments/c3", "night_threads/B_1/reactions/D",
    "shared_nights/B/ended/1", "profile_stats/B",
    "night_photos/B/nights/1", "night_photos/B/nights/1/photos/P2",
    "activity/B/items/c_4", "activity/B/items/r_B_1_P2",
    "night_threads/B_1_P2", "night_threads/B_1_P2/reactions/D",
  ]) {
    assert.equal(await exists(kept), true, kept);
  }
  assert.deepEqual(deletedFiles, [
    {name: "avatars/A.jpg", options: {ignoreNotFound: true}},
  ]);
  assert.deepEqual(deletedPrefixes, ["night_photos/A/"]);
});

test("a retried deletion still releases a handle whose profile is gone", async () => {
  await seed();
  await db.doc("usernames/x").set({uid: "A"});
  await db.doc("usernames/y").set({uid: "B"});
  await deleteAccount({
    db,
    auth: {deleteUser: async () => {}},
    bucket: {
      file: () => ({delete: async () => {}}),
      deleteFiles: async () => {},
    },
    uid: "A",
    authTime: Date.now() / 1000,
  });
  assert.equal(await exists("usernames/x"), false);
  assert.equal(await exists("usernames/y"), true);
});

test("deletion requires recent authentication before deleting data", async () => {
  await seed();
  await assert.rejects(
      deleteAccount({db, auth: {}, uid: "alice", authTime: 1}),
      /sign in again/,
  );
  assert.equal(
      (await db.doc("users/alice/night_events/night1").get()).exists,
      true,
  );
});

// eslint-disable-next-line require-jsdoc
function lookup(overrides = {}) {
  return lookupDrink({
    db,
    uid: "alice",
    data: {query: "2 caballitos de mezcal"},
    purchase: null,
    generate: async () => JSON.stringify({
      name: "Mezcal", volumeMl: 44, abv: 42, calories: 103,
      minutes: 15, category: "agave", quantity: 2,
    }),
    ...overrides,
  });
}

test("a free account gets five drink lookups and is told what is left", async () => {
  for (let i = 0; i < 5; i++) {
    const result = await lookup();
    assert.equal(result.drink.name, "Mezcal");
    assert.equal(result.remaining, 4 - i);
  }
  await assert.rejects(lookup(), /limit/);
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).data()
          .counts.lookup,
      5,
  );
});

test("a listed tester is paid without a receipt and binds no purchase", async () => {
  // The case the allowlist exists for: a TestFlight tester has a sandbox
  // purchase that cannot be verified in production, so `purchase` is null.
  // Past the free five, and with no allowance reported back.
  for (let i = 0; i < 8; i++) {
    const result = await lookup({tester: true});
    assert.equal(result.remaining, null);
  }
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).data()
          .counts.lookup,
      8,
  );
  // No receipt means nothing to bind: a tester must not take ownership of a
  // transaction key, which is what stops two accounts sharing one purchase.
  assert.equal((await db.collection("purchase_owners").get()).empty, true);
});

test("with everyone paid, a free account looks up past five with no allowance", async () => {
  for (let i = 0; i < 8; i++) {
    const result = await lookup({everyonePaid: true});
    assert.equal(result.remaining, null);
  }
  // Still no receipt, so still nothing bound to this account.
  assert.equal((await db.collection("purchase_owners").get()).empty, true);
});

test("spent lookups leave the free night report untouched", async () => {
  await seed();
  for (let i = 0; i < 5; i++) await lookup();
  const result = await report(async () => "TONIGHT: Arrange a sober ride.");
  assert.match(result.report, /sober ride/);
});

test("a failed lookup still costs the quota it reserved", async () => {
  // The reservation is committed before the model is asked, so a model that
  // answers with junk cannot be retried for free.
  await assert.rejects(
      lookup({generate: async () => "I am not JSON"}),
      /Could not read/,
  );
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).data()
          .counts.lookup,
      1,
  );
});

test("a lookup is refused while the account is being deleted", async () => {
  await db.doc("account_deletions/alice").set({requested_at: 1});
  await assert.rejects(lookup(), /deletion is in progress/);
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).exists,
      false,
  );
});

test("a purchase bound to another account cannot grant paid lookups", async () => {
  await db.doc("purchase_owners/Production-123").set({uid: "bob"});
  await assert.rejects(
      lookup({purchase: {key: "Production-123"}}),
      /another account/,
  );
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).exists,
      false,
  );
});

test("a purchase bound to another account cannot grant paid quotas", async () => {
  await seed();
  await db.doc("purchase_owners/Production-123").set({uid: "bob"});
  await assert.rejects(
      report(async () => "Never called", {purchase: {key: "Production-123"}}),
      /another account/,
  );
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).exists,
      false,
  );
});

// --- Morning recovery plans -------------------------------------------------
const {
  loadMorningContext,
  assertPlannable,
  finalizePlan,
  resetLibraryCache,
} = require("../recovery/morning");
const {parsePlan} = require("../recovery/plan");
const {normalizeName} = require("../recovery/library");

const DAY_MS = 24 * 60 * 60 * 1000;
// Two beers, computed the way validateAlcoholDose checks them.
const BEER_GRAMS = 355 * (5 / 100) * 2 * 0.789;
const BEER = {
  name: "Beer", quantity: 2, volumeMlPerServing: 355, abv: 5,
  grams: BEER_GRAMS, standardDrinks: BEER_GRAMS / 14,
};
// A Tuesday check-in at 9 in Mexico: a light night, early, a workday.
const MORNING = {
  symptoms: ["headache"], checkInHour: 9, endHour: 2, weekday: 3,
  country: "MX", estimatedBacNow: 0, drinks: [BEER],
  alcoholDose: {
    grams: BEER_GRAMS, standardDrinks: BEER_GRAMS / 14, loggedServings: 2,
    missingServings: 0, otherGroups: 0, otherGrams: 0, largestEntry: BEER,
  },
};
const LIBRARY_ITEM = {
  countries: ["MX"], goodFor: ["headache"], avoidWhen: [],
  severities: ["light", "moderate"], timeOfDay: ["early"], effort: "buy",
  review: "approved", photoStatus: "ready", createdAt: 1,
  pendingPlanPaths: [],
};
const today = () => new Date().toISOString().slice(0, 10);

// Four of each kind, so dropping one already-seen item still leaves the
// three the shortlist needs before it widens its window.
// eslint-disable-next-line require-jsdoc
async function seedLibrary() {
  resetLibraryCache();
  for (const [id, kind, name] of [
    ["b1", "breakfast", "Huevos rancheros"],
    ["b2", "breakfast", "Chilaquiles Verdes"],
    ["b3", "breakfast", "Molletes"],
    ["b4", "breakfast", "Caldo de pollo"],
    ["a1", "activity", "Short walk"],
    ["a2", "activity", "Cold shower"],
    ["a3", "activity", "Nap"],
    ["a4", "activity", "Stretch"],
  ]) {
    await db.doc(`recovery_library/${id}`).set({
      ...LIBRARY_ITEM, kind, name, normalizedName: normalizeName(name),
      photoUrl: `https://photos.test/${id}.jpg`,
    });
  }
}

// What Claude answers, picking the first item it was shown of each kind.
const reply = (ctx, over) => ({
  headline: "Two beers and a 2am finish: go gentle this morning.",
  rightNow: [{
    icon: "drop.fill", title: "Big glass of water",
    why: "You logged no water last night.",
  }],
  breakfast: {
    id: ctx.shortlist.breakfasts[0].id,
    why: "Salty and warm for the headache.", when: "within the hour",
  },
  fallback: {title: "Plain toast"},
  activities: [{
    id: ctx.shortlist.activities[0].id, why: "Fresh air helps the head.",
  }],
  skip: {title: "Coffee on empty", why: "Eat first, then coffee."},
  ...over,
});

// What requestReport does for a morning: the context first, then a
// `generate` that parses the model's JSON and finalizes the plan. `over`
// replaces parts of the model's answer.
// eslint-disable-next-line require-jsdoc
async function planWith(over = {}, {id = "e1", onCall, ...rest} = {}) {
  const ctx = await loadMorningContext({
    db, uid: "alice", payload: MORNING, rng: () => 0,
  });
  assertPlannable(ctx);
  return generateReport({
    db,
    uid: "alice",
    data: {kind: "morning", id, payload: MORNING},
    purchase: null,
    generate: async () => {
      if (onCall) onCall();
      return finalizePlan({
        db, uid: "alice", eventId: id, ctx, now: Date.now(), dailyCap: 10,
        parsed: parsePlan(JSON.stringify(reply(ctx, over)), ctx),
      });
    },
    ...rest,
  });
}

test("morning: a plan is saved per night, reused, and spent once", async () => {
  await seedLibrary();
  let calls = 0;
  const onCall = () => calls++;
  const results = await Promise.all(
      [1, 2, 3].map(() => planWith({}, {onCall})),
  );
  assert.equal(calls, 1);
  const saved = (await db.doc("users/alice/night_recoveries/e1").get()).data();
  assert.equal(saved.type, "morning");
  assert.equal(saved.version, 2);
  assert.equal(typeof saved.created_at, "number");
  assert.deepEqual(saved.symptoms, ["headache"]);
  assert.equal(saved.severity, "light");
  assert.deepEqual(saved.safety, {dontDrive: false, medicalHelp: false});
  assert.deepEqual(saved.plan.breakfast, {
    itemId: "b1", name: "Huevos rancheros",
    why: "Salty and warm for the headache.", when: "within the hour",
    photoUrl: "https://photos.test/b1.jpg",
  });
  assert.deepEqual(saved.plan.activities, [{
    itemId: "a1", name: "Short walk", why: "Fresh air helps the head.",
    photoUrl: "https://photos.test/a1.jpg",
  }]);
  assert.deepEqual(saved.plan.fallback, {title: "Plain toast"});
  // One caller built it; the others waited on it or read it back.
  const built = results.filter((r) => r.remaining !== undefined);
  assert.deepEqual(built, [{morning: saved, remaining: 2}]);
  for (const other of results.filter((r) => r.remaining === undefined)) {
    assert.ok(other.pending === true || other.morning, JSON.stringify(other));
  }
  assert.deepEqual(await planWith({}, {onCall}), {morning: saved});
  assert.equal(calls, 1);
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).data()
          .counts.morning,
      1,
  );
});

test("morning: three free plans a month, counted down, then refused", async () => {
  await seedLibrary();
  for (const [i, left] of [2, 1, 0].entries()) {
    const result = await planWith({}, {id: `e${i + 1}`});
    assert.equal(result.morning.type, "morning");
    assert.equal(result.remaining, left);
  }
  await assert.rejects(
      planWith({}, {id: "e4"}),
      (e) => e.code === "resource-exhausted",
  );
  assert.equal(
      (await db.doc("users/alice/night_recoveries/e4").get()).exists,
      false,
  );
  // Billed as paid: past the free three, with no allowance to show.
  const tester = await planWith({}, {id: "e5", tester: true});
  assert.equal(tester.morning.type, "morning");
  assert.equal(tester.remaining, null);
});

test("morning: with everyone paid, a free account plans past three", async () => {
  await seedLibrary();
  for (const id of ["e1", "e2", "e3", "e4"]) {
    const result = await planWith({}, {id, everyonePaid: true});
    assert.equal(result.morning.type, "morning");
    assert.equal(result.remaining, null);
  }
});

test("morning: a new breakfast joins the library once, waiting for a photo", async () => {
  await seedLibrary();
  const result = await planWith({breakfast: {
    new: {name: "Tacos de canasta", effort: "buy"},
    why: "Soft and salty.", when: "on the way to work",
  }});
  const pending = await db.collection("recovery_library")
      .where("review", "==", "pending").get();
  assert.equal(pending.size, 1);
  const item = pending.docs[0];
  const {createdAt, ...labels} = item.data();
  assert.equal(typeof createdAt, "number");
  assert.deepEqual(labels, {
    name: "Tacos de canasta", title: "Tacos de canasta", kind: "breakfast",
    countries: ["MX"],
    goodFor: ["headache"], avoidWhen: [], severities: ["light"],
    effort: "buy", timeOfDay: ["early"], normalizedName: "tacos de canasta",
    photoUrl: null, photoStatus: "generating", review: "pending",
    pendingPlanPaths: ["users/alice/night_recoveries/e1"],
  });
  assert.deepEqual(result.morning.plan.breakfast, {
    itemId: item.id, name: "Tacos de canasta", why: "Soft and salty.",
    when: "on the way to work", photoUrl: null,
  });
  const saved = (await db.doc("users/alice/night_recoveries/e1").get()).data();
  assert.deepEqual(saved.plan.breakfast, result.morning.plan.breakfast);
  assert.equal((await db.collection("recovery_library").get()).size, 9);
  assert.deepEqual(
      (await db.doc("recovery_meta/photos").get()).data(),
      {day: today(), count: 1},
  );
});

test("morning: a new item named like one in the library reuses it", async () => {
  await seedLibrary();
  // Someone else's proposal, not reviewed yet: it is matched, but its photo
  // reaches nobody else before the owner approves it.
  await db.doc("recovery_library/p1").set({
    ...LIBRARY_ITEM, kind: "activity", name: "Sauna", normalizedName: "sauna",
    review: "pending", photoUrl: "https://photos.test/p1.jpg",
  });
  const first = await planWith({breakfast: {
    new: {name: "chilaquiles verdes!", effort: "cook"}, why: "W", when: "now",
  }});
  assert.deepEqual(first.morning.plan.breakfast, {
    itemId: "b2", name: "Chilaquiles Verdes", why: "W", when: "now",
    photoUrl: "https://photos.test/b2.jpg",
  });
  const second = await planWith({activities: [
    {new: {name: "The Sauna", effort: "none"}, why: "Heat."},
  ]}, {id: "e2"});
  assert.deepEqual(second.morning.plan.activities, [
    {itemId: "p1", name: "Sauna", why: "Heat.", photoUrl: null},
  ]);
  assert.equal((await db.collection("recovery_library").get()).size, 9);
  assert.equal((await db.doc("recovery_meta/photos").get()).exists, false);
});

test("morning: past the daily photo cap a new item is capped and the plan still saves", async () => {
  await seedLibrary();
  await db.doc("recovery_meta/photos").set({day: today(), count: 10});
  const result = await planWith({breakfast: {
    new: {name: "Tamales", effort: "buy"}, why: "W", when: "now",
  }});
  const found = await db.collection("recovery_library")
      .where("normalizedName", "==", "tamales").get();
  assert.equal(found.size, 1);
  const item = found.docs[0];
  assert.equal(item.data().photoStatus, "capped");
  assert.equal(item.data().review, "pending");
  assert.deepEqual(
      item.data().pendingPlanPaths,
      ["users/alice/night_recoveries/e1"],
  );
  assert.equal(result.morning.plan.breakfast.itemId, item.id);
  assert.equal(result.morning.plan.breakfast.photoUrl, null);
  const saved = (await db.doc("users/alice/night_recoveries/e1").get()).data();
  assert.equal(saved.plan.breakfast.itemId, item.id);
  assert.deepEqual(
      (await db.doc("recovery_meta/photos").get()).data(),
      {day: today(), count: 10},
  );
});

test("morning: what a plan picked 10 days ago is left out of the next shortlist", async () => {
  await seedLibrary();
  const now = Date.now();
  const record = (daysAgo, breakfast, activity) => ({
    type: "morning", version: 2, created_at: now - daysAgo * DAY_MS,
    plan: {
      breakfast: {itemId: breakfast}, activities: [{itemId: activity}],
    },
  });
  await db.doc("users/alice/night_recoveries/n1").set(record(10, "b1", "a1"));
  await db.doc("users/alice/night_recoveries/n2").set(record(40, "b2", "a2"));
  await db.doc("users/alice/night_recoveries/n3").set({
    type: "recovery", created_at: now - DAY_MS, report: "Old brief.",
  });
  const ctx = await loadMorningContext({
    db, uid: "alice", payload: MORNING, now, rng: () => 0,
  });
  const ids = (items) => items.map((item) => item.id).sort();
  assert.deepEqual(ids(ctx.shortlist.breakfasts), ["b2", "b3", "b4"]);
  assert.deepEqual(ids(ctx.shortlist.activities), ["a2", "a3", "a4"]);
});

test("morning: a check-in nothing fits is refused without spending a plan", async () => {
  // A library with nothing for Mexico, then one with breakfasts only.
  await seedLibrary();
  for (const id of ["b1", "b2", "b3", "b4", "a1", "a2", "a3", "a4"]) {
    await db.doc(`recovery_library/${id}`).update({countries: ["US"]});
  }
  resetLibraryCache();
  let calls = 0;
  const onCall = () => calls++;
  await assert.rejects(
      planWith({}, {onCall}),
      (e) => e.code === "failed-precondition",
  );
  await db.doc("recovery_library/b1").update({countries: ["MX"]});
  resetLibraryCache();
  await assert.rejects(
      planWith({}, {onCall}),
      (e) => e.code === "failed-precondition",
  );
  assert.equal(calls, 0);
  assert.equal(
      (await db.doc("users/alice/report_usage/current").get()).exists,
      false,
  );
  assert.equal((await db.collection("users/alice/report_jobs").get()).empty,
      true);
});

test("morning: a reply that fails validation is a failed attempt, retried", async () => {
  await seedLibrary();
  // An id off the list is repaired now; a plan with nothing to do right
  // now cannot be.
  await assert.rejects(planWith({rightNow: []}), /try again/);
  const jobs = await db.collection("users/alice/report_jobs").get();
  assert.equal(jobs.docs[0].data().status, "failed");
  assert.equal(
      (await db.doc("users/alice/night_recoveries/e1").get()).exists,
      false,
  );
  const retried = await planWith();
  assert.equal(retried.morning.type, "morning");
  assert.equal((await jobs.docs[0].ref.get()).data().attempts, 2);
});

test("morning: an old build's recovery request never replaces a morning plan", async () => {
  await seedLibrary();
  const {morning: saved} = await planWith();
  const before = (await db.doc("users/alice/report_usage/current").get())
      .data();
  let calls = 0;
  await assert.rejects(
      generateReport({
        db,
        uid: "alice",
        data: {kind: "recovery", id: "e1", payload: {peakBac: 0.08}},
        purchase: null,
        generate: async () => {
          calls++;
          return "A recovery brief.";
        },
      }),
      (e) => e.code === "failed-precondition",
  );
  assert.equal(calls, 0);
  assert.deepEqual(
      (await db.doc("users/alice/night_recoveries/e1").get()).data(), saved);
  // Nothing spent, and no job left behind: only the morning plan's own.
  assert.deepEqual(
      (await db.doc("users/alice/report_usage/current").get()).data(), before);
  assert.equal((await db.collection("users/alice/report_jobs").get()).size, 1);
});

// social: usernames
const {claimUsername, searchUsers} = require("../social");

const claim = (uid, username) => claimUsername({db, uid, data: {username}});
const search = (uid, query) => searchUsers({db, uid, data: {query}});

test("social: claiming a username writes the handle and public profile", async () => {
  const result = await claim("a", "Lorenzo");
  assert.deepEqual(result, {username: "lorenzo"});
  const profile = (await db.doc("public_profiles/a").get()).data();
  assert.equal(profile.username, "lorenzo");
  assert.match(profile.avatar_color, /^#[0-9A-F]{6}$/i);
  assert.equal((await db.doc("usernames/lorenzo").get()).data().uid, "a");
});

test("social: a taken username is rejected case-insensitively", async () => {
  await claim("a", "lorenzo");
  await assert.rejects(
      claim("b", "LORENZO"),
      (e) => e.code === "already-exists" && e.message === "That username is taken.",
  );
});

test("social: disallowed usernames are rejected", async () => {
  for (const name of ["ab", "admin", "bad name", 7]) {
    await assert.rejects(
        claim("a", name),
        (e) => e.code === "invalid-argument" &&
          e.message === "That username isn't allowed.",
    );
  }
});

test("social: concurrent claims of one name produce a single owner", async () => {
  const results = await Promise.allSettled([claim("a", "same"), claim("b", "same")]);
  assert.equal(results.filter((r) => r.status === "fulfilled").length, 1);
  const winner = results[0].status === "fulfilled" ? "a" : "b";
  assert.equal((await db.doc("usernames/same").get()).data().uid, winner);
});

test("social: renaming frees the old name and keeps the avatar color", async () => {
  await claim("a", "lorenzo");
  const before = (await db.doc("public_profiles/a").get()).data();
  await claim("a", "newname");
  assert.equal((await db.doc("usernames/lorenzo").get()).exists, false);
  assert.equal((await db.doc("usernames/newname").get()).data().uid, "a");
  const after = (await db.doc("public_profiles/a").get()).data();
  assert.equal(after.username, "newname");
  assert.equal(after.avatar_color, before.avatar_color);
  assert.deepEqual(await claim("b", "lorenzo"), {username: "lorenzo"});
});

test("social: re-claiming your current name succeeds", async () => {
  await claim("a", "lorenzo");
  assert.deepEqual(await claim("a", "Lorenzo"), {username: "lorenzo"});
  assert.equal((await db.doc("usernames/lorenzo").get()).data().uid, "a");
});

test("social: search matches by prefix and hides blocks in both directions", async () => {
  await claim("a", "lorenzo");
  await claim("b", "lola");
  await claim("c", "other");
  const found = await search("b", "LO");
  assert.deepEqual(found.results.map((r) => r.uid), ["a"]);
  assert.equal(found.results[0].username, "lorenzo");
  assert.equal(found.results[0].photo_url, null);
  assert.ok(found.results[0].avatar_color);
  assert.deepEqual((await search("b", "l")).results, []);

  await db.doc("blocks/a/blocked/b").set({uid: "b", created_at: 1});
  assert.deepEqual((await search("b", "lo")).results, []);
  assert.deepEqual((await search("a", "lo")).results, []);

  await claim("d", "lolo");
  await db.doc("blocks/c/blocked/d").set({uid: "d", created_at: 1});
  await db.doc("blocks/c/blocked/a").set({uid: "a", created_at: 1});
  assert.deepEqual((await search("c", "lo")).results.map((r) => r.uid), ["b"]);
  assert.deepEqual((await search("d", "lo")).results.map((r) => r.uid), ["b", "a"]);
});

// social: requests, friendships, blocks
const social = require("../social");

const makeNotify = () => {
  const calls = [];
  const notify = async (...args) => {
    calls.push(args);
  };
  return {calls, notify};
};
const call = (fn, uid, data, notify) => social[fn]({db, uid, data, notify});
const exists = async (path) => (await db.doc(path).get()).exists;
const countDocs = async (path) => (await db.collection(path).get()).size;

const twoUsers = async () => {
  await claim("A", "alice");
  await claim("B", "bobby");
};

test("social: request then accept creates both friendships and notifies", async () => {
  await twoUsers();
  const {calls, notify} = makeNotify();
  assert.deepEqual(
      await call("sendFriendRequest", "A", {toUid: "B"}, notify),
      {status: "requested"},
  );
  const request = (await db.doc("friend_requests/A_B").get()).data();
  assert.equal(request.from, "A");
  assert.equal(request.to, "B");
  assert.equal(typeof request.created_at, "number");

  assert.deepEqual(
      await call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify),
      {status: "friends"},
  );
  assert.equal(await exists("friend_requests/A_B"), false);
  assert.equal(typeof (await db.doc("friendships/A/friends/B").get()).data().since, "number");
  assert.equal(typeof (await db.doc("friendships/B/friends/A").get()).data().since, "number");
  assert.deepEqual(calls, [["B", "request", "alice"], ["A", "accepted", "bobby", "B"]]);
});

test("social: mutual pending requests become friends with no requests left", async () => {
  await twoUsers();
  const {calls, notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  assert.deepEqual(
      await call("sendFriendRequest", "B", {toUid: "A"}, notify),
      {status: "friends"},
  );
  assert.equal(await countDocs("friend_requests"), 0);
  assert.equal(await exists("friendships/A/friends/B"), true);
  assert.equal(await exists("friendships/B/friends/A"), true);
  assert.deepEqual(calls, [["B", "request", "alice"], ["A", "accepted", "bobby", "B"]]);
});

test("social: declining deletes the request without a friendship", async () => {
  await twoUsers();
  const {calls, notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  assert.deepEqual(
      await call("respondToFriendRequest", "B", {fromUid: "A", accept: false}, notify),
      {status: "declined"},
  );
  assert.equal(await countDocs("friend_requests"), 0);
  assert.equal(await exists("friendships/A/friends/B"), false);
  assert.equal(await exists("friendships/B/friends/A"), false);
  assert.deepEqual(calls, [["B", "request", "alice"]]);
});

test("social: responding to a missing request is not-found", async () => {
  await twoUsers();
  await assert.rejects(
      call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, makeNotify().notify),
      (e) => e.code === "not-found",
  );
  assert.equal(await exists("friendships/A/friends/B"), false);
});

test("social: cancelling removes only the callers own pending request", async () => {
  await twoUsers();
  const {notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("cancelFriendRequest", "B", {toUid: "A"}, notify);
  assert.equal(await exists("friend_requests/A_B"), true);
  await call("cancelFriendRequest", "A", {toUid: "B"}, notify);
  assert.equal(await exists("friend_requests/A_B"), false);
});

test("social: removing a friend deletes both sides without notifying", async () => {
  await twoUsers();
  const {calls, notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify);
  calls.length = 0;
  await call("removeFriend", "A", {friendUid: "B"}, notify);
  assert.equal(await exists("friendships/A/friends/B"), false);
  assert.equal(await exists("friendships/B/friends/A"), false);
  assert.deepEqual(calls, []);
});

test("social: requests need usernames on both sides", async () => {
  await claim("B", "bobby");
  const {calls, notify} = makeNotify();
  await assert.rejects(
      call("sendFriendRequest", "A", {toUid: "B"}, notify),
      (e) => e.code === "failed-precondition",
  );
  await claim("A", "alice");
  await assert.rejects(
      call("sendFriendRequest", "A", {toUid: "Z"}, notify),
      (e) => e.code === "not-found",
  );
  assert.equal(await countDocs("friend_requests"), 0);
  assert.deepEqual(calls, []);
});

test("social: requesting yourself is rejected and an existing friend is a no-op", async () => {
  await twoUsers();
  const {calls, notify} = makeNotify();
  await assert.rejects(
      call("sendFriendRequest", "A", {toUid: "A"}, notify),
      (e) => e.code === "invalid-argument",
  );
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify);
  calls.length = 0;
  assert.deepEqual(
      await call("sendFriendRequest", "A", {toUid: "B"}, notify),
      {status: "friends"},
  );
  assert.equal(await countDocs("friend_requests"), 0);
  assert.deepEqual(calls, []);
});

test("social: a failing notify does not fail the callable", async () => {
  await twoUsers();
  const notify = async () => {
    throw new Error("push down");
  };
  assert.deepEqual(
      await call("sendFriendRequest", "A", {toUid: "B"}, notify),
      {status: "requested"},
  );
  assert.equal(await exists("friend_requests/A_B"), true);
});

test("social: blocking removes friendship and requests both ways and bars requests", async () => {
  await twoUsers();
  await claim("C", "carol");
  const {notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify);
  await call("sendFriendRequest", "A", {toUid: "C"}, notify);
  await call("sendFriendRequest", "C", {toUid: "A"}, notify);
  await db.doc("friend_requests/B_A").set({from: "B", to: "A", created_at: 1});

  await call("blockUser", "A", {targetUid: "B"}, notify);
  const block = (await db.doc("blocks/A/blocked/B").get()).data();
  assert.equal(block.uid, "B");
  assert.equal(typeof block.created_at, "number");
  assert.equal(await exists("friendships/A/friends/B"), false);
  assert.equal(await exists("friendships/B/friends/A"), false);
  assert.equal(await exists("friend_requests/B_A"), false);
  assert.equal(await exists("friendships/A/friends/C"), true);

  await assert.rejects(
      call("sendFriendRequest", "B", {toUid: "A"}, notify),
      (e) => e.code === "permission-denied",
  );
  await assert.rejects(
      call("sendFriendRequest", "A", {toUid: "B"}, notify),
      (e) => e.code === "permission-denied",
  );
  assert.equal(await exists("friend_requests/B_A"), false);

  await call("unblockUser", "A", {targetUid: "B"}, notify);
  assert.equal(await exists("blocks/A/blocked/B"), false);
  assert.deepEqual(
      await call("sendFriendRequest", "B", {toUid: "A"}, notify),
      {status: "requested"},
  );
});

test("social: blocking clears a pending request in the other direction", async () => {
  await twoUsers();
  const {notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("blockUser", "A", {targetUid: "B"}, notify);
  assert.equal(await countDocs("friend_requests"), 0);
});

test("social: a block bars accepting an already-pending request", async () => {
  await twoUsers();
  const {notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await db.doc("blocks/B/blocked/A").set({uid: "A", created_at: 1});
  await assert.rejects(
      call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify),
      (e) => e.code === "permission-denied",
  );
  assert.equal(await exists("friendships/A/friends/B"), false);
});

test("social: responding without an explicit accept flag is rejected", async () => {
  await twoUsers();
  const {notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  for (const payload of [{fromUid: "A"}, {fromUid: "A", accept: "true"}]) {
    await assert.rejects(
        call("respondToFriendRequest", "B", payload, notify),
        (e) => e.code === "invalid-argument",
    );
  }
  assert.equal(await exists("friend_requests/A_B"), true);
  assert.equal(await exists("friendships/B/friends/A"), false);
});

test("social: sending with both request docs already present ends with friends", async () => {
  await twoUsers();
  await db.doc("friend_requests/A_B").set({from: "A", to: "B", created_at: 1});
  await db.doc("friend_requests/B_A").set({from: "B", to: "A", created_at: 1});
  const {notify} = makeNotify();
  assert.deepEqual(
      await call("sendFriendRequest", "A", {toUid: "B"}, notify),
      {status: "friends"},
  );
  assert.equal(await countDocs("friend_requests"), 0);
  assert.equal(await exists("friendships/A/friends/B"), true);
  assert.equal(await exists("friendships/B/friends/A"), true);
});

// --- Friends v1: social graph and shared nights rules ----------------------
const futureTs = () => Timestamp.fromMillis(Date.now() + 3600 * 1000);
const pastTs = () => Timestamp.fromMillis(Date.now() - 60 * 1000);
const NIGHT = {
  started_at: 1, last_drink_at: 2, samples: [], drinks: [],
};
// Client writes go through validNight, which wants real times: between
// 2020-01-01 and now + 2 days, the last drink and end not before the start.
// (Seeded docs above bypass the rules and keep the short started_at 1.)
const S = Date.now() - 3600 * 1000;
const LIVE = {
  started_at: S, last_drink_at: S + 60000, samples: [], drinks: [],
};
const seedFriendship = (owner, friend) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(
        doc(ctx.firestore(), `friendships/${owner}/friends/${friend}`),
        {created_at: 1},
    );
  });
const seedNight = (uid, expires) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `shared_nights/${uid}`), {
      ...NIGHT, expires_at: expires,
    });
  });

test("a friend reads an unexpired shared night; expired, stranger, anon cannot", async () => {
  await seedFriendship("alice", "bob");
  await seedNight("alice", futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, "shared_nights/alice")));
  const carol = env.authenticatedContext("carol").firestore();
  await assertFails(getDoc(doc(carol, "shared_nights/alice")));
  const anon = env.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(anon, "shared_nights/alice")));
  // Owner always reads.
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(getDoc(doc(alice, "shared_nights/alice")));
});

test("a friend cannot read a shared night once expires_at has passed", async () => {
  await seedFriendship("alice", "bob");
  await seedNight("alice", pastTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDoc(doc(bob, "shared_nights/alice")));
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(getDoc(doc(alice, "shared_nights/alice")));
});

test("a friend can get a missing shared night; a stranger still cannot", async () => {
  await seedFriendship("alice", "bob");
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, "shared_nights/alice")));
  const carol = env.authenticatedContext("carol").firestore();
  await assertFails(getDoc(doc(carol, "shared_nights/alice")));
  const anon = env.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(anon, "shared_nights/alice")));
});

test("friendship is directional for the night read", async () => {
  // bob lists alice as a friend, but alice's doc has no bob entry.
  await seedFriendship("bob", "alice");
  await seedNight("alice", futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDoc(doc(bob, "shared_nights/alice")));
});

test("owner writes a valid shared night but nothing outside the allowlist or limits", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const ref = doc(alice, "shared_nights/alice");
  const good = {...LIVE, ended_at: S + 120000, expires_at: futureTs()};
  await assertSucceeds(setDoc(ref, good));
  await assertSucceeds(setDoc(ref, {...good, samples: [{t: 1, bac: 0.01}]}));
  await assertSucceeds(updateDoc(ref, {last_drink_at: S + 5}));
  await assertFails(setDoc(ref, {...good, notes: "secret"}));
  await assertFails(setDoc(ref, {...good, driving_mode: true}));
  await assertFails(setDoc(ref, {...good, bac_limit: 0.05}));
  await assertFails(setDoc(ref, {...good, samples: new Array(301).fill(0)}));
  await assertFails(setDoc(ref, {...good, drinks: new Array(101).fill(0)}));
  await assertFails(setDoc(ref, {...good, expires_at: Date.now() + 1000}));
  await assertFails(setDoc(ref, {...good, started_at: "x"}));
  await assertFails(setDoc(ref, {...good, ended_at: "x"}));
  // An update that smuggles a forbidden key is rejected too.
  await assertFails(updateDoc(ref, {notes: "secret"}));
  await assertSucceeds(deleteDoc(ref));
});

test("nobody else writes or deletes someone's shared night", async () => {
  await seedFriendship("alice", "bob");
  await seedNight("alice", futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(setDoc(doc(bob, "shared_nights/alice"), {
    ...NIGHT, expires_at: futureTs(),
  }));
  await assertFails(deleteDoc(doc(bob, "shared_nights/alice")));
});

test("server-only social collections reject every client write", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  for (const path of [
    "public_profiles/alice", "usernames/alice", "friend_requests/alice_bob",
    "friendships/alice/friends/bob", "blocks/alice/blocked/bob",
    "reports/r1", "push_tokens/alice",
  ]) {
    await assertFails(setDoc(doc(alice, path), {from: "alice", to: "bob"}));
  }
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "public_profiles/alice"), {a: 1});
  });
  await assertFails(deleteDoc(doc(alice, "public_profiles/alice")));
});

test("social reads: profiles to any signed-in user, graph only to its owner or party", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const f = ctx.firestore();
    await setDoc(doc(f, "public_profiles/x"), {username: "x"});
    await setDoc(doc(f, "usernames/x"), {uid: "x"});
    await setDoc(doc(f, "friend_requests/alice_bob"), {
      from: "alice", to: "bob", created_at: 1,
    });
    await setDoc(doc(f, "friendships/alice/friends/bob"), {created_at: 1});
    await setDoc(doc(f, "blocks/alice/blocked/bob"), {created_at: 1});
    await setDoc(doc(f, "reports/r1"), {a: 1});
    await setDoc(doc(f, "push_tokens/alice"), {a: 1});
  });
  const alice = env.authenticatedContext("alice").firestore();
  const bob = env.authenticatedContext("bob").firestore();
  const carol = env.authenticatedContext("carol").firestore();
  const anon = env.unauthenticatedContext().firestore();
  await assertSucceeds(getDoc(doc(carol, "public_profiles/x")));
  await assertFails(getDoc(doc(anon, "public_profiles/x")));
  await assertFails(getDoc(doc(carol, "usernames/x")));
  await assertSucceeds(getDoc(doc(alice, "friend_requests/alice_bob")));
  await assertSucceeds(getDoc(doc(bob, "friend_requests/alice_bob")));
  await assertFails(getDoc(doc(carol, "friend_requests/alice_bob")));
  await assertSucceeds(getDoc(doc(alice, "friendships/alice/friends/bob")));
  await assertFails(getDoc(doc(bob, "friendships/alice/friends/bob")));
  await assertSucceeds(getDoc(doc(alice, "blocks/alice/blocked/bob")));
  await assertFails(getDoc(doc(bob, "blocks/alice/blocked/bob")));
  await assertFails(getDoc(doc(alice, "reports/r1")));
  await assertFails(getDoc(doc(alice, "push_tokens/alice")));
});

test("incognito is accepted on night events and incognito_by_default on profiles", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(
      setDoc(doc(alice, "users/alice/night_events/a"), {...EVENT, incognito: true}),
  );
  await assertFails(
      setDoc(doc(alice, "users/alice/night_events/b"), {...EVENT, incognito: "yes"}),
  );
  await assertSucceeds(
      setDoc(doc(alice, "users/alice/profiles/alice"), {...PROFILE, incognito_by_default: true}),
  );
  await assertFails(
      setDoc(doc(alice, "users/alice/profiles/alice"), {...PROFILE, incognito_by_default: 1}),
  );
});

test("profiles take share_stats_with_friends as a bool; docs without it stay valid", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const ref = doc(alice, "users/alice/profiles/alice");
  const merge = {merge: true};
  // A doc from a build before the switch synced has no key and is still valid.
  await assertSucceeds(setDoc(ref, PROFILE));
  await assertSucceeds(
      setDoc(ref, {...PROFILE, incognito_by_default: true}, merge),
  );
  // A newer build adds it to that doc, the way pushProfile merges.
  await assertSucceeds(
      setDoc(ref, {...PROFILE, share_stats_with_friends: false}, merge),
  );
  await assertSucceeds(updateDoc(ref, {share_stats_with_friends: true}));
  await assertSucceeds(
      setDoc(ref, {...PROFILE, share_stats_with_friends: false}),
  );
  // Anything but a bool is denied, on create and on update.
  await assertFails(updateDoc(ref, {share_stats_with_friends: "no"}));
  await assertFails(updateDoc(ref, {share_stats_with_friends: 0}));
  await assertFails(
      setDoc(doc(alice, "users/alice/profiles/alice2"), {...PROFILE, share_stats_with_friends: null}),
  );
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(
      setDoc(doc(bob, "users/bob/profiles/bob"), {...PROFILE, share_stats_with_friends: "yes"}),
  );
});

test("request inbox queries succeed with a party filter, unfiltered list fails", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "friend_requests/alice_bob"), {
      from: "alice", to: "bob", created_at: 1,
    });
  });
  const bob = env.authenticatedContext("bob").firestore();
  const alice = env.authenticatedContext("alice").firestore();
  const col = (c) => collection(c, "friend_requests");
  await assertSucceeds(getDocs(query(col(bob), where("to", "==", "bob"))));
  await assertSucceeds(
      getDocs(query(col(alice), where("from", "==", "alice"))),
  );
  await assertFails(getDocs(col(bob)));
  await assertFails(getDocs(query(col(bob), where("to", "==", "alice"))));
});

test("shared night expires_at is capped near 24 h", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const at = (ms) => ({
    ...LIVE, expires_at: Timestamp.fromMillis(Date.now() + ms),
  });
  const ref = doc(alice, "shared_nights/alice");
  await assertSucceeds(setDoc(ref, at(24 * 3600 * 1000)));
  await assertFails(setDoc(ref, at(30 * 24 * 3600 * 1000)));
});

test("friends cannot list shared_nights or read after owner tombstone", async () => {
  await seedFriendship("alice", "bob");
  await seedNight("alice", futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDocs(collection(bob, "shared_nights")));
  await assertSucceeds(getDoc(doc(bob, "shared_nights/alice")));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"), {a: 1});
  });
  await assertFails(getDoc(doc(bob, "shared_nights/alice")));
});

// --- Ended copies: shared_nights/{uid}/ended/{started_at} -------------------
const ENDED = {...NIGHT, ended_at: 3};
const seedEnded = (uid, started, expires) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `shared_nights/${uid}/ended/${started}`),
        {...ENDED, started_at: started, expires_at: expires});
  });
// The query FriendsStore runs: only unexpired copies. The bound must be at
// or after request.time (a bound at the client's own clock is denied), so
// the app queries 10 minutes past its clock, as here, newest 10 first.
const unexpiredEnded = (fs, uid) => query(
    collection(fs, `shared_nights/${uid}/ended`),
    where("expires_at", ">",
        Timestamp.fromMillis(Date.now() + 10 * 60 * 1000)),
    orderBy("expires_at", "desc"), limit(10));

test("ended copies: the owner writes a valid copy keyed by started_at", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const good = {...LIVE, ended_at: S + 120000, expires_at: futureTs()};
  const ref = doc(alice, `shared_nights/alice/ended/${S}`);
  await assertSucceeds(setDoc(ref, good));
  await assertSucceeds(setDoc(ref, {...good, last_drink_at: S + 4}));
  await assertSucceeds(getDoc(ref));
  // The id must be the night's started_at.
  await assertFails(setDoc(doc(alice, `shared_nights/alice/ended/${S + 1}`),
      good));
  await assertFails(setDoc(doc(alice, "shared_nights/alice/ended/x"), good));
  // Only ended nights, with the main doc's allowlist and limits.
  await assertFails(setDoc(ref, {...LIVE, expires_at: futureTs()}));
  await assertFails(setDoc(ref, {...good, ended_at: "x"}));
  await assertFails(setDoc(ref, {...good, notes: "secret"}));
  await assertFails(setDoc(ref, {...good, samples: new Array(301).fill(0)}));
  await assertFails(setDoc(ref, {
    ...good, expires_at: Timestamp.fromMillis(Date.now() + 30 * 3600 * 1000),
  }));
  await assertSucceeds(deleteDoc(ref));
});

test("shared nights: absurd times are rejected, inverted ones kept, main and ended", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const main = doc(alice, "shared_nights/alice");
  const good = {...LIVE, ended_at: S + 120000, expires_at: futureTs()};
  await assertSucceeds(setDoc(main, good));
  const tooLate = Date.now() + 3 * 86400 * 1000;
  for (const bad of [1e300, -1e300, NaN, Infinity, -Infinity, -1, 1,
    1577836800000, tooLate]) {
    await assertFails(setDoc(main, {...good, started_at: bad}));
    await assertFails(setDoc(main, {...good, last_drink_at: bad}));
    await assertFails(setDoc(main, {...good, ended_at: bad}));
  }
  // The last drink or the end before the start: builds in the field write a
  // backdated last drink, so order isn't checked (readers clamp it).
  await assertSucceeds(setDoc(main, {...good, last_drink_at: S - 60000}));
  await assertSucceeds(setDoc(main, {...good, ended_at: S - 60000}));
  // A live night (no ended_at) is still fine.
  await assertSucceeds(setDoc(main, {...LIVE, expires_at: futureTs()}));

  const ref = doc(alice, `shared_nights/alice/ended/${S}`);
  await assertSucceeds(setDoc(ref, good));
  for (const bad of [1e300, NaN, Infinity, -Infinity, -1, tooLate]) {
    await assertFails(setDoc(ref, {...good, last_drink_at: bad}));
    await assertFails(setDoc(ref, {...good, ended_at: bad}));
  }
  await assertSucceeds(setDoc(ref, {...good, last_drink_at: S - 60000}));
  await assertSucceeds(setDoc(ref, {...good, ended_at: S - 60000}));
  // A bad started_at can't even name its copy, but is rejected regardless.
  await assertFails(setDoc(doc(alice, "shared_nights/alice/ended/1"),
      {...good, started_at: 1}));
});

test("ended copies: nobody else writes or deletes them", async () => {
  await seedFriendship("alice", "bob");
  await seedEnded("alice", 1, futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  const ref = doc(bob, "shared_nights/alice/ended/1");
  await assertFails(setDoc(ref, {...ENDED, expires_at: futureTs()}));
  await assertFails(deleteDoc(ref));
  await assertFails(setDoc(doc(bob, "shared_nights/alice/ended/7"),
      {...ENDED, started_at: 7, expires_at: futureTs()}));
});

test("ended copies: friends get and list unexpired copies only", async () => {
  await seedFriendship("alice", "bob");
  await seedEnded("alice", 1, futureTs());
  await seedEnded("alice", 2, pastTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, "shared_nights/alice/ended/1")));
  await assertFails(getDoc(doc(bob, "shared_nights/alice/ended/2")));
  const listed = await assertSucceeds(getDocs(unexpiredEnded(bob, "alice")));
  assert.deepEqual(listed.docs.map((d) => d.id), ["1"]);
  // An unconstrained list, or one reaching back past now, is denied.
  await assertFails(getDocs(collection(bob, "shared_nights/alice/ended")));
  await assertFails(getDocs(query(
      collection(bob, "shared_nights/alice/ended"),
      where("expires_at", ">", Timestamp.fromMillis(0)))));
  // The owner reads all of theirs.
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(getDocs(collection(alice, "shared_nights/alice/ended")));
  await assertSucceeds(getDoc(doc(alice, "shared_nights/alice/ended/2")));
});

test("ended copies: strangers, anon and a tombstoned owner's friends see none", async () => {
  await seedFriendship("bob", "alice"); // directional: not alice's friend
  await seedEnded("alice", 1, futureTs());
  for (const fs of [
    env.authenticatedContext("bob").firestore(),
    env.authenticatedContext("carol").firestore(),
    env.unauthenticatedContext().firestore(),
  ]) {
    await assertFails(getDoc(doc(fs, "shared_nights/alice/ended/1")));
    await assertFails(getDocs(unexpiredEnded(fs, "alice")));
  }
  await seedFriendship("alice", "erin");
  const erin = env.authenticatedContext("erin").firestore();
  await assertSucceeds(getDocs(unexpiredEnded(erin, "alice")));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"), {a: 1});
  });
  await assertFails(getDoc(doc(erin, "shared_nights/alice/ended/1")));
  await assertFails(getDocs(unexpiredEnded(erin, "alice")));
});

// --- Photo posts: night_photos/{uid}/nights/{started}/photos/{photoId} -----
// Visibility follows the shared night (started_at S here, a real time, as the
// rules compare string(started_at) with the path id).
const PHOTOS = `night_photos/alice/nights/${S}/photos`;
const seedLiveNight = (uid, started, expires) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `shared_nights/${uid}`),
        {...NIGHT, started_at: started, expires_at: expires});
  });
const seedPhoto = (path = `${PHOTOS}/p1`) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), path),
        {uid: "alice", expires_at: futureTs()});
  });

test("photo posts: owner and friends read while the night is visible", async () => {
  await seedFriendship("alice", "bob");
  await seedLiveNight("alice", S, futureTs());
  await seedPhoto();
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(fs, `${PHOTOS}/p1`)));
  }
  const bob = env.authenticatedContext("bob").firestore();
  const listed = await assertSucceeds(getDocs(collection(bob, PHOTOS)));
  assert.deepEqual(listed.docs.map((d) => d.id), ["p1"]);
});

test("photo posts: a friend runs the app's query, newest first, 50 at most", async () => {
  await seedFriendship("alice", "bob");
  await seedLiveNight("alice", S, futureTs());
  await env.withSecurityRulesDisabled(async (ctx) => {
    for (const [id, takenAt] of [["p1", S + 1000], ["p2", S + 3000],
      ["p3", S + 2000]]) {
      await setDoc(doc(ctx.firestore(), `${PHOTOS}/${id}`),
          {taken_at: takenAt, main_url: "m", drink_number: 1,
            expires_at: futureTs()});
    }
  });
  // PhotoFeedStore's listener: order(by: "taken_at", descending: true),
  // limit(to: 50).
  const appQuery = (fs) => query(collection(fs, PHOTOS),
      orderBy("taken_at", "desc"), limit(50));
  for (const uid of ["bob", "alice"]) {
    const fs = env.authenticatedContext(uid).firestore();
    const listed = await assertSucceeds(getDocs(appQuery(fs)));
    assert.deepEqual(listed.docs.map((d) => d.id), ["p2", "p3", "p1"]);
  }
  await assertFails(getDocs(appQuery(
      env.authenticatedContext("carol").firestore())));
});

test("photo posts: an ended copy keeps the night's photos visible", async () => {
  await seedFriendship("alice", "bob");
  // A newer night T replaced the main doc; night S lives on as its copy.
  await seedLiveNight("alice", S + 1000, futureTs());
  await seedPhoto();
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await seedEnded("alice", S, futureTs());
  await assertSucceeds(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await assertSucceeds(getDocs(collection(bob, PHOTOS)));
  // Once the copy expires the photos hide again.
  await seedEnded("alice", S, pastTs());
  await assertFails(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await assertFails(getDocs(collection(bob, PHOTOS)));
});

test("photo posts: hidden once the night is gone or expired", async () => {
  await seedFriendship("alice", "bob");
  await seedPhoto();
  const bob = env.authenticatedContext("bob").firestore();
  const alice = env.authenticatedContext("alice").firestore();
  // No main doc and no ended copy.
  await assertFails(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await assertFails(getDocs(collection(bob, PHOTOS)));
  // The main doc has expired.
  await seedLiveNight("alice", S, pastTs());
  await assertFails(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await assertFails(getDocs(collection(bob, PHOTOS)));
  // The owner still reads their own.
  await assertSucceeds(getDoc(doc(alice, `${PHOTOS}/p1`)));
  await assertSucceeds(getDocs(collection(alice, PHOTOS)));
});

test("photo posts: strangers, anon, tombstoned owners and every client write fail", async () => {
  await seedFriendship("alice", "bob");
  await seedFriendship("bob", "carol"); // directional: not alice's friend
  await seedLiveNight("alice", S, futureTs());
  await seedPhoto();
  const bob = env.authenticatedContext("bob").firestore();
  const alice = env.authenticatedContext("alice").firestore();
  for (const fs of [
    env.authenticatedContext("carol").firestore(),
    env.unauthenticatedContext().firestore(),
  ]) {
    await assertFails(getDoc(doc(fs, `${PHOTOS}/p1`)));
    await assertFails(getDocs(collection(fs, PHOTOS)));
  }
  // Nobody writes, not even the owner, on any level of the path.
  for (const fs of [alice, bob]) {
    await assertFails(setDoc(doc(fs, `${PHOTOS}/p2`), {uid: "alice"}));
    await assertFails(updateDoc(doc(fs, `${PHOTOS}/p1`), {caption: "x"}));
    await assertFails(deleteDoc(doc(fs, `${PHOTOS}/p1`)));
    await assertFails(setDoc(
        doc(fs, `night_photos/alice/nights/${S}`), {expires_at: futureTs()}));
    // The attempt counters are server-only, the owner's own included.
    await assertFails(setDoc(doc(fs, "night_photos/alice"), {last_at: 0}));
    await assertFails(getDoc(doc(fs, "night_photos/alice")));
    await assertFails(getDoc(doc(fs, `night_photos/alice/nights/${S}`)));
  }
  await assertSucceeds(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"), {a: 1});
  });
  await assertFails(getDoc(doc(bob, `${PHOTOS}/p1`)));
  await assertFails(getDocs(collection(bob, PHOTOS)));
});

test("photo threads: summary readable only while the photo exists", async () => {
  await seedFriendship("alice", "bob");
  await seedLiveNight("alice", S, futureTs());
  await seedPhoto();
  const photoKey = `night_threads/alice_${S}_p1`;
  await env.withSecurityRulesDisabled(async (ctx) => {
    const fs = ctx.firestore();
    await setDoc(doc(fs, photoKey), {owner: "alice", started_at: S});
    await setDoc(doc(fs, `${photoKey}/reactions/bob`),
        {uid: "bob", emoji: "beer"});
    await setDoc(doc(fs, `night_threads/alice_${S}`),
        {owner: "alice", started_at: S});
  });
  const bob = env.authenticatedContext("bob").firestore();
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(getDoc(doc(bob, photoKey)));
  await assertSucceeds(getDoc(doc(bob, `${photoKey}/reactions/bob`)));
  await assertSucceeds(getDoc(doc(alice, photoKey)));
  await assertFails(getDoc(
      doc(env.authenticatedContext("carol").firestore(), photoKey)));
  // The two-part night key keeps working as before.
  await assertSucceeds(getDoc(doc(bob, `night_threads/alice_${S}`)));
  // Photo deleted: the thread summary and reaction hide.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), `${PHOTOS}/p1`));
  });
  await assertFails(getDoc(doc(bob, photoKey)));
  await assertFails(getDoc(doc(bob, `${photoKey}/reactions/bob`)));
  await assertFails(getDoc(doc(alice, photoKey)));
  // A thread for a photo that never existed is hidden too.
  await assertFails(getDoc(doc(bob, `night_threads/alice_${S}_nope`)));
  await assertSucceeds(getDoc(doc(bob, `night_threads/alice_${S}`)));
});

// --- Friends v1: reports, push tokens, request pushes -----------------------
const {
  reportUser,
  registerPushToken,
  unregisterPushToken,
  notifyFromPushTokens,
} = require("../social");
const PUSH_TOKEN = "cd".repeat(32);

test("social: reportUser writes a report document", async () => {
  await claim("B", "bobby");
  const logged = [];
  const original = console.error;
  console.error = (...args) => logged.push(args);
  try {
    await reportUser({db, uid: "A", data: {targetUid: "B", kind: "photo"}});
  } finally {
    console.error = original;
  }
  const snap = await db.collection("reports").get();
  assert.equal(snap.size, 1);
  const report = snap.docs[0].data();
  assert.equal(report.reporter, "A");
  assert.equal(report.target_uid, "B");
  assert.equal(report.kind, "photo");
  assert.equal(typeof report.created_at, "number");
  assert.ok(logged.some((args) => args[0] === "SOCIAL_REPORT"));
});

test("social: reportUser rejects bad kinds, self and missing targets", async () => {
  for (const data of [
    {targetUid: "B", kind: "spam"},
    {targetUid: "A", kind: "photo"},
    {kind: "photo"},
    {targetUid: "a/b", kind: "photo"},
  ]) {
    await assert.rejects(
        reportUser({db, uid: "A", data}),
        (e) => e.code === "invalid-argument",
    );
  }
  assert.equal(await countDocs("reports"), 0);
});

test("social: reportUser rejects a target with no public profile", async () => {
  await assert.rejects(
      reportUser({db, uid: "A", data: {targetUid: "ghost", kind: "photo"}}),
      (e) => e.code === "not-found",
  );
  assert.equal(await countDocs("reports"), 0);
});

test("social: unregisterPushToken deletes only the caller's token", async () => {
  const other = "ef".repeat(32);
  await registerPushToken({
    db, uid: "A", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  await registerPushToken({
    db, uid: "B", data: {token: other, environment: "sandbox"},
  });
  const unregister = (uid, token) =>
    unregisterPushToken({db, uid, data: {token}});
  assert.deepEqual(await unregister("A", PUSH_TOKEN),
      {status: "unregistered"});
  assert.equal(await exists("push_tokens/A"), false);
  assert.equal(await exists("push_tokens/B"), true);
  // Signing out twice (no token stored any more) is fine.
  assert.deepEqual(await unregister("A", PUSH_TOKEN),
      {status: "unregistered"});
  // A bad or missing token is refused.
  for (const token of [undefined, "nothex", 7]) {
    await assert.rejects(unregister("B", token),
        (e) => e.code === "invalid-argument");
  }
  // A signed-out phone gets no pushes for that account.
  const sent = [];
  const notify = notifyFromPushTokens({db,
    send: async (...args) => sent.push(args)});
  await notify("A", "request", "bobby");
  assert.deepEqual(sent, []);
});

test("social: unregistering an old phone keeps the account's newer token", async () => {
  const newer = "ab".repeat(32);
  // The account moved to a new phone; the old phone signs out later.
  await registerPushToken({
    db, uid: "A", data: {token: newer, environment: "production"},
  });
  assert.deepEqual(
      await unregisterPushToken({db, uid: "A", data: {token: PUSH_TOKEN}}),
      {status: "kept"});
  assert.equal((await db.doc("push_tokens/A").get()).data().token, newer);
});

test("social: registerPushToken stores the token and validates it", async () => {
  await registerPushToken({
    db, uid: "A", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  const stored = (await db.doc("push_tokens/A").get()).data();
  assert.equal(stored.token, PUSH_TOKEN);
  assert.equal(stored.environment, "sandbox");
  assert.equal(typeof stored.updated_at, "number");
  for (const data of [
    {token: "nothex", environment: "sandbox"},
    {token: PUSH_TOKEN, environment: "staging"},
  ]) {
    await assert.rejects(
        registerPushToken({db, uid: "B", data}),
        (e) => e.code === "invalid-argument",
    );
  }
  assert.equal(await exists("push_tokens/B"), false);
});

test("social: registerPushToken stores the app's known features", async () => {
  const register = (features) => registerPushToken({
    db, uid: "A", data: {token: PUSH_TOKEN, environment: "sandbox", features},
  });
  const stored = async () =>
    (await db.doc("push_tokens/A").get()).data().features;
  await register(["threads"]);
  assert.deepEqual(await stored(), ["threads"]);
  // Names this backend doesn't know are dropped; repeats are kept once.
  await register(["threads", "future", "threads"]);
  assert.deepEqual(await stored(), ["threads"]);
  // An older app sends none, and re-registering clears what a newer one set.
  await register(undefined);
  assert.deepEqual(await stored(), []);
  for (const features of ["threads", [1], new Array(6).fill("threads")]) {
    await assert.rejects(register(features),
        (e) => e.code === "invalid-argument");
  }
  assert.deepEqual(await stored(), []);
});

test("social: notifyFromPushTokens sends the exact copy", async () => {
  await registerPushToken({
    db, uid: "B", data: {token: PUSH_TOKEN, environment: "production"},
  });
  const sent = [];
  const notify = notifyFromPushTokens({
    db,
    send: async (environment, token, payload) => {
      sent.push({environment, token, payload});
      return {status: 200, reason: ""};
    },
  });
  await notify("B", "request", "alice");
  await notify("B", "accepted", "alice");
  await notify("B", "contact", "alice");
  await notify("B", "contactNoProfile", "alice");
  const push = (body, route) => ({
    environment: "production",
    token: PUSH_TOKEN,
    payload: {
      aps: {alert: {body}, sound: "default"},
      route,
      username: "alice",
    },
  });
  assert.deepEqual(sent, [
    push("@alice sent you a friend request", "friends"),
    push("@alice accepted your friend request", "friends"),
    push("@alice is on TrackSip. Add them as a friend", "add"),
    push("@alice is on TrackSip Social. Create your profile to add them",
        "social"),
  ]);
  assert.equal(await exists("push_tokens/B"), true);
});

test("social: notifyFromPushTokens does nothing without a token", async () => {
  let calls = 0;
  const notify = notifyFromPushTokens({
    db, send: async () => {
      calls++;
      return {status: 200};
    },
  });
  await notify("nobody", "request", "alice");
  assert.equal(calls, 0);
});

test("social: a 410 or BadDeviceToken removes the stored token", async () => {
  for (const result of [
    {status: 410, reason: "Unregistered"},
    {status: 400, reason: "BadDeviceToken"},
  ]) {
    await registerPushToken({
      db, uid: "B", data: {token: PUSH_TOKEN, environment: "sandbox"},
    });
    await notifyFromPushTokens({db, send: async () => result})(
        "B", "request", "alice");
    assert.equal(await exists("push_tokens/B"), false);
  }
});

test("social: other APNs failures keep the token", async () => {
  await registerPushToken({
    db, uid: "B", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  await notifyFromPushTokens({
    db, send: async () => ({status: 429, reason: "TooManyRequests"}),
  })("B", "request", "alice");
  assert.equal(await exists("push_tokens/B"), true);
});

test("social: a token moves to the account that registered it last", async () => {
  await registerPushToken({
    db, uid: "A", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  await registerPushToken({
    db, uid: "C", data: {token: "ef".repeat(32), environment: "sandbox"},
  });
  await registerPushToken({
    db, uid: "B", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  assert.equal(await exists("push_tokens/A"), false);
  assert.equal((await db.doc("push_tokens/B").get()).data().token, PUSH_TOKEN);
  assert.equal(await exists("push_tokens/C"), true);
  // Re-registering your own token keeps it.
  await registerPushToken({
    db, uid: "B", data: {token: PUSH_TOKEN, environment: "sandbox"},
  });
  assert.equal(await exists("push_tokens/B"), true);
});

test("social: an account being deleted cannot claim, request, respond or register", async () => {
  await twoUsers();
  await call("sendFriendRequest", "B", {toUid: "A"}, makeNotify().notify);
  await db.doc("account_deletions/A").set({startedAt: 1});
  const deleting = (e) => e.code === "failed-precondition";
  await assert.rejects(claim("A", "another"), deleting);
  assert.equal(await exists("usernames/another"), false);
  await assert.rejects(
      call("sendFriendRequest", "A", {toUid: "B"}, makeNotify().notify),
      deleting,
  );
  await assert.rejects(
      call("respondToFriendRequest", "A", {fromUid: "B", accept: true},
          makeNotify().notify),
      deleting,
  );
  assert.equal(await exists("friendships/A/friends/B"), false);
  assert.equal(await exists("friend_requests/B_A"), true);
  await assert.rejects(
      registerPushToken({
        db, uid: "A", data: {token: PUSH_TOKEN, environment: "sandbox"},
      }),
      deleting,
  );
  assert.equal(await exists("push_tokens/A"), false);
  // A fresh account that never had a profile is also refused a username.
  await db.doc("account_deletions/Z").set({startedAt: 1});
  await assert.rejects(claim("Z", "zed"), deleting);
  assert.equal(await exists("public_profiles/Z"), false);
});

test("public_profiles can be fetched by id but not listed", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "public_profiles/x"), {username: "x"});
  });
  const carol = env.authenticatedContext("carol").firestore();
  await assertSucceeds(getDoc(doc(carol, "public_profiles/x")));
  await assertFails(getDocs(collection(carol, "public_profiles")));
  await assertFails(
      getDocs(query(collection(carol, "public_profiles"),
          where("username", "==", "x"))),
  );
});

// social: people you might know

const befriend = async (a, b) => {
  await db.doc(`friendships/${a}/friends/${b}`).set({since: 1});
  await db.doc(`friendships/${b}/friends/${a}`).set({since: 1});
};

test("social: suggestions are friends of friends, ranked by mutuals", async () => {
  for (const [uid, name] of [["A", "alice"], ["B", "bobby"], ["C", "carla"],
    ["D", "diego"], ["E", "elena"], ["F", "fabio"]]) {
    await claim(uid, name);
  }
  // A's friends: B, C. B knows D and E; C knows D. F blocked A.
  await befriend("A", "B");
  await befriend("A", "C");
  await befriend("B", "D");
  await befriend("B", "E");
  await befriend("C", "D");
  await befriend("C", "F");
  await db.doc("blocks/F/blocked/A").set({uid: "A", created_at: 1});

  const {results} = await social.suggestFriends({db, uid: "A"});
  assert.deepEqual(results.map((r) => [r.uid, r.mutual_count]),
      [["D", 2], ["E", 1]]);
  assert.equal(results[0].username, "diego");
  assert.ok(["bobby", "carla"].includes(results[0].mutual_username));
  assert.equal(results[1].mutual_username, "bobby");

  // Blocking E hides them; becoming friends with D drops them.
  await db.doc("blocks/A/blocked/E").set({uid: "E", created_at: 1});
  await befriend("A", "D");
  assert.deepEqual((await social.suggestFriends({db, uid: "A"})).results, []);
});

test("social: suggestions are empty with no friends", async () => {
  await claim("A", "alice");
  assert.deepEqual(await social.suggestFriends({db, uid: "A"}), {results: []});
});

const contactsCall = (uid, phones,
    {lookup, hasPhone, notify, now = 1000} = {}) =>
  social.matchContacts({
    db, uid, data: {phones}, now,
    lookupPhones: lookup || (async () => []),
    hasPhone: hasPhone || (async () => true),
    notify: notify || (async () => {}),
  });

test("social: contacts on Social come back; others are nudged, not shown", async () => {
  await claim("A", "alice");
  await claim("B", "bobby");
  await claim("C", "carla");
  await befriend("A", "C");
  const directory = {
    "+525500000001": "B", "+525500000002": "C", "+525500000003": "D",
    "+525500000004": "A",
  };
  const seen = [];
  const lookup = async (phones) => {
    seen.push(...phones);
    return phones.filter((p) => directory[p])
        .map((phone) => ({uid: directory[phone], phone}));
  };
  const {calls, notify} = makeNotify();

  const {results} = await contactsCall("A",
      [" +525500000001 ", "+525500000001", "+525500000002", "+525500000003",
        "+525500000004", "5255000000", "not-a-number", "+0123456789", 7],
      {lookup, notify});
  assert.deepEqual(seen,
      ["+525500000001", "+525500000002", "+525500000003", "+525500000004"]);
  // B is on Social and not a friend; C is already a friend; D has no profile
  // and is never revealed; A is the caller.
  assert.deepEqual(results.map((r) => [r.uid, r.in_contacts]), [["B", true]]);
  assert.deepEqual(calls,
      [["B", "contact", "alice"], ["D", "contactNoProfile", "alice"]]);
  // Only who has a profile has a bell, and it says who.
  const row = (await db.doc("activity/B/items/k_A").get()).data();
  assert.deepEqual([row.kind, row.from_name], ["contact", "alice"]);
  assert.equal(await exists("activity/D/items/k_A"), false);
  // Nothing from the contact list is stored.
  const stored = JSON.stringify(
      (await db.collection("contact_nudges").get()).docs.map((d) => d.data()));
  assert.ok(!stored.includes("+5255"));
});

test("social: contacts return the matched numbers, never no-profile uids", async () => {
  await claim("A", "alice");
  await claim("B", "bobby");
  await claim("C", "carla");
  await befriend("A", "B");
  const phones = ["+525500000001", "+525500000002", "+525500000003",
    "+525500000004"];
  const owners = {
    "+525500000001": "B", "+525500000002": "C", "+525500000003": "D",
    "+525500000004": "A",
  };
  const lookup = async (list) =>
    list.map((phone) => ({uid: owners[phone], phone}));
  const {results, on_tracksip: onTrackSip} =
    await contactsCall("A", phones, {lookup});
  assert.deepEqual(results.map((r) => r.uid), ["C"]); // B is a friend
  assert.deepEqual([...onTrackSip].sort(),
      ["+525500000001", "+525500000002", "+525500000003"]); // not A's own
  assert.ok(!JSON.stringify(results).includes("D"));
});

test("social: blocked people's numbers are in on_tracksip but not results", async () => {
  await claim("A", "alice");
  await claim("B", "bobby");
  await claim("C", "carla");
  await db.doc("blocks/A/blocked/B").set({uid: "B", created_at: 1});
  await db.doc("blocks/C/blocked/A").set({uid: "A", created_at: 1});
  const {calls, notify} = makeNotify();
  const lookup = async () => [
    {uid: "B", phone: "+525500000001"}, {uid: "C", phone: "+525500000002"},
  ];
  const {results, on_tracksip: onTrackSip} = await contactsCall("A",
      ["+525500000001", "+525500000002"], {lookup, notify});
  assert.deepEqual(results, []);
  assert.deepEqual([...onTrackSip].sort(),
      ["+525500000001", "+525500000002"]);
  assert.deepEqual(calls, []);
});

test("social: contact pushes are at most one a day and once per sender", async () => {
  await claim("A", "alice");
  await claim("E", "erika");
  await claim("B", "bobby");
  const lookup = async () => [{uid: "B", phone: "+525500000001"}];
  const {calls, notify} = makeNotify();
  const p = ["+525500000001"];
  await contactsCall("A", p, {lookup, notify, now: 1000});
  await contactsCall("E", p, {lookup, notify, now: 2000});
  await contactsCall("A", p, {lookup, notify, now: 1000 + 2 * 86400000});
  await contactsCall("E", p, {lookup, notify, now: 1000 + 2 * 86400000});
  assert.deepEqual(calls,
      [["B", "contact", "alice"], ["B", "contact", "erika"]]);
});

test("social: contact matching needs a profile and is rate limited", async () => {
  const p = ["+525500000001"];
  await assert.rejects(contactsCall("A", p),
      (e) => e.code === "failed-precondition");
  await claim("A", "alice");
  assert.equal(social.CONTACT_CALLS_PER_DAY, 2);
  for (let i = 0; i < 2; i++) await contactsCall("A", p);
  await assert.rejects(contactsCall("A", p),
      (e) => e.code === "resource-exhausted");
  await contactsCall("A", p, {now: 1000 + 86400000});
  await assert.rejects(contactsCall("A", "+525500000001"),
      (e) => e.code === "invalid-argument");
});

test("social: contact matching needs a verified number", async () => {
  await claim("A", "alice");
  const p = ["+525512345678"];
  await assert.rejects(contactsCall("A", p, {hasPhone: async () => false}),
      (e) => e.code === "failed-precondition" &&
        /Add your number first/.test(e.message));
  // The refusal did not spend a check: both daily calls still succeed.
  for (let i = 0; i < social.CONTACT_CALLS_PER_DAY; i++) {
    await contactsCall("A", p);
  }
});

test("social: old builds sending emails are told to update", async () => {
  await claim("A", "alice");
  await assert.rejects(
      social.matchContacts({
        db, uid: "A", data: {emails: ["a@x.com"]}, now: 1000,
        lookupPhones: async () => [], hasPhone: async () => true,
        notify: async () => {},
      }),
      (e) => e.code === "failed-precondition" &&
        e.message === "Update TrackSip to find friends from your contacts.");
});

test("social: contact matching checks the first 2000 valid numbers", async () => {
  await claim("A", "alice");
  assert.equal(social.CONTACT_PHONES_MAX, 2000);
  assert.equal(social.CONTACT_PAYLOAD_MAX, 5000);
  const phones = (n) => Array.from({length: n},
      (_, i) => `+52550${String(i).padStart(7, "0")}`);
  const seen = [];
  const lookup = async (list) => {
    seen.push(list);
    return [];
  };
  // Junk and duplicates don't use up the 2000.
  await contactsCall("A", ["junk", "+525500000000", ...phones(2500)], {lookup});
  assert.equal(seen[0].length, 2000);
  assert.equal(seen[0][0], "+525500000000");
  assert.equal(seen[0][1999], "+525500001999");
  // A non-array or an absurd payload is still refused, before the daily
  // limit is counted.
  await assert.rejects(contactsCall("A", phones(5001), {lookup}),
      (e) => e.code === "invalid-argument");
  await assert.rejects(contactsCall("A", "+525500000000", {lookup}),
      (e) => e.code === "invalid-argument");
  await contactsCall("A", phones(5000), {lookup});
  assert.equal(seen[1].length, 2000);
});

// interactions: reactions
const interactions = require("../interactions");

const {Timestamp: AdminTimestamp} = require("firebase-admin/firestore");
const T = 1700000000000;
const inMs = (ms) => AdminTimestamp.fromMillis(Date.now() + ms);
// Thread docs are collected by TTL a grace period after the night expires.
const graceAfter = (night) => night.expires_at.toMillis() +
  interactions.THREAD_GRACE_MS;
const seedSharedNight = (owner = "A", overrides = {}) =>
  db.doc(`shared_nights/${owner}`).set({
    started_at: T,
    last_drink_at: T,
    samples: [],
    drinks: [],
    expires_at: inMs(3600 * 1000),
    ...overrides,
  });
const react = (uid, emoji, {notify = makeNotify().notify, now, owner = "A",
  startedAt = T} = {}) =>
  interactions.reactToNight({db, uid,
    data: {owner, startedAt, emoji}, notify, now});
const threadDoc = async () =>
  (await db.doc(`night_threads/A_${T}`).get()).data();
const reactionsSetup = async () => {
  await claim("A", "alice");
  await claim("B", "bobby");
  await befriend("A", "B");
  await seedSharedNight();
};

test("interactions: reacting sets one reaction and counts", async () => {
  await reactionsSetup();
  const night = (await db.doc("shared_nights/A").get()).data();
  assert.deepEqual(await react("B", "beer"), {emoji: "beer"});
  const thread = await threadDoc();
  assert.equal(thread.reactions.beer, 1);
  assert.deepEqual(thread.reactors, ["B"]);
  assert.equal(thread.expires_at.toMillis(), graceAfter(night));
  const mine = (await db.doc(`night_threads/A_${T}/reactions/B`).get()).data();
  assert.equal(mine.expires_at.toMillis(), graceAfter(night));
  assert.equal(mine.emoji, "beer");
  assert.equal(mine.username, "bobby");
  assert.equal(mine.uid, "B");
});

test("interactions: changing a reaction moves the count, null removes, same emoji is a no-op", async () => {
  await reactionsSetup();
  await react("B", "beer");
  await react("B", "water");
  let thread = await threadDoc();
  assert.equal(thread.reactions.beer || 0, 0);
  assert.equal(thread.reactions.water, 1);
  // Sending the reaction already held keeps it and counts it once.
  assert.deepEqual(await react("B", "water"), {emoji: "water"});
  thread = await threadDoc();
  assert.equal(thread.reactions.water, 1);
  assert.deepEqual(thread.reactors, ["B"]);
  assert.deepEqual(await react("B", null), {emoji: null});
  thread = await threadDoc();
  assert.equal(thread.reactions.water || 0, 0);
  assert.deepEqual(thread.reactors, []);
  assert.equal(await exists(`night_threads/A_${T}/reactions/B`), false);
});

test("interactions: a repeated or out-of-order reaction never flips the result", async () => {
  await reactionsSetup();
  // Double tap beer then remove, handled by the server in reverse order.
  assert.deepEqual(await react("B", null), {emoji: null});
  assert.deepEqual(await react("B", "beer"), {emoji: "beer"});
  // The app now asks for beer again: it stays beer.
  assert.deepEqual(await react("B", "beer"), {emoji: "beer"});
  assert.equal((await threadDoc()).reactions.beer, 1);
});

test("interactions: reaction counts never go negative", async () => {
  await reactionsSetup();
  await react("B", null);
  await react("B", null);
  await react("B", "beer");
  await react("B", null);
  await react("B", null);
  const thread = await threadDoc();
  for (const count of Object.values(thread.reactions)) {
    assert.ok(count >= 0);
  }
});

test("interactions: the owner reacts to their own night without a push", async () => {
  await reactionsSetup();
  const {calls, notify} = makeNotify();
  assert.deepEqual(await react("A", "beer", {notify, now: 0}),
      {emoji: "beer"});
  const thread = await threadDoc();
  assert.equal(thread.reactions.beer, 1);
  assert.deepEqual(thread.reactors, ["A"]);
  assert.deepEqual(thread.unpushed_reactors || [], []);
  // A friend reacting later is not grouped with the owner as "1 other".
  await react("B", "water", {notify, now: 1000});
  assert.deepEqual(calls.map(([to, kind, p]) => [to, kind, p.others]),
      [["A", "reaction", 0]]);
});

test("interactions: ex-friends and blocked people cannot react", async () => {
  await reactionsSetup();
  await claim("C", "carla");
  await claim("D", "dina");
  await befriend("A", "D");
  await db.doc("blocks/A/blocked/D").set({uid: "D", created_at: 1});
  await claim("E", "elena");
  await befriend("A", "E");
  await db.doc("blocks/E/blocked/A").set({uid: "A", created_at: 1});
  const denied = (e) => e.code === "permission-denied";
  await assert.rejects(react("C", "beer"), denied);
  await assert.rejects(react("D", "beer"), denied);
  await assert.rejects(react("E", "beer"), denied);
  await assert.rejects(react("B", "pizza"),
      (e) => e.code === "invalid-argument");
  // Only a beer or a water.
  await assert.rejects(react("B", "fire"),
      (e) => e.code === "invalid-argument");
});

test("interactions: stale or expired nights are not found", async () => {
  await reactionsSetup();
  const notFound = (e) => e.code === "not-found";
  await assert.rejects(react("B", "beer", {startedAt: T + 1}), notFound);
  await seedSharedNight("A", {expires_at: inMs(-60 * 1000)});
  await assert.rejects(react("B", "beer"), notFound);
  await assert.rejects(react("B", "beer", {owner: "Z"}), notFound);
});

test("interactions: reacting needs a username", async () => {
  await reactionsSetup();
  await db.doc("friendships/A/friends/X").set({since: 1});
  await assert.rejects(react("X", "beer"),
      (e) => e.code === "failed-precondition");
});

test("interactions: reaction pushes are grouped", async () => {
  await reactionsSetup();
  await claim("C", "carla");
  await claim("D", "dina");
  await befriend("A", "C");
  await befriend("A", "D");
  const {calls, notify} = makeNotify();
  const minute = 60 * 1000;
  await react("B", "beer", {notify, now: 0});
  assert.deepEqual(calls, [["A", "reaction", {
    from: "bobby", owner: "A", ownerName: "alice", startedAt: T,
    emoji: "🍻", others: 0,
  }]]);
  await react("C", "water", {notify, now: minute});
  assert.equal(calls.length, 1);
  await react("D", "beer", {notify, now: 16 * minute});
  assert.equal(calls.length, 2);
  assert.equal(calls[1][2].from, "dina");
  assert.equal(calls[1][2].others, 1);
  await react("B", "water", {notify, now: 40 * minute});
  assert.equal(calls.length, 2);
});

test("interactions: a failing push does not undo the reaction", async () => {
  await reactionsSetup();
  const original = console.error;
  console.error = () => {};
  try {
    const notify = async () => {
      throw new Error("push down");
    };
    assert.deepEqual(await react("B", "beer", {notify}), {emoji: "beer"});
  } finally {
    console.error = original;
  }
  assert.equal((await threadDoc()).reactions.beer, 1);
});

test("interactions: others never counts the pusher or removed reactions", async () => {
  await reactionsSetup();
  await claim("C", "carla");
  await claim("D", "dina");
  await befriend("A", "C");
  await befriend("A", "D");
  const minute = 60 * 1000;
  const first = makeNotify();
  await react("B", "beer", {notify: first.notify, now: 0});
  await react("C", "water", {notify: first.notify, now: minute});
  await react("C", "beer", {notify: first.notify, now: 20 * minute});
  assert.equal(first.calls.length, 2);
  assert.equal(first.calls[1][2].from, "carla");
  assert.equal(first.calls[1][2].others, 0);

  await db.recursiveDelete(db.collection("night_threads"));
  const second = makeNotify();
  await react("B", "beer", {notify: second.notify, now: 0});
  await react("C", "water", {notify: second.notify, now: minute});
  await react("C", null, {notify: second.notify, now: 2 * minute});
  await react("D", "water", {notify: second.notify, now: 20 * minute});
  assert.equal(second.calls.length, 2);
  assert.equal(second.calls[1][2].from, "dina");
  assert.equal(second.calls[1][2].others, 0);
});

// interactions: comments
const comment = (uid, text, {notify = makeNotify().notify, now = 1000000,
  owner = "A", startedAt = T} = {}) =>
  interactions.addComment({db, uid,
    data: {owner, startedAt, text}, notify, now});
const uncomment = (uid, commentId, {owner = "A", startedAt = T} = {}) =>
  interactions.deleteComment({db, uid,
    data: {owner, startedAt, commentId}});
const thread = (uid, {owner = "A", startedAt = T} = {}) =>
  interactions.getNightThread({db, uid, data: {owner, startedAt}});
const commentsSetup = async () => {
  await reactionsSetup();
  await claim("C", "carla");
  await befriend("A", "C");
};
const invalid = (message) => (e) =>
  e.code === "invalid-argument" && e.message === message;

test("interactions: adding a comment trims the text and updates the summary", async () => {
  await commentsSetup();
  const night = (await db.doc("shared_nights/A").get()).data();
  const result = await comment("B", "  hola  ");
  assert.equal(result.text, "hola");
  assert.deepEqual(result.mentions, []);
  assert.equal(result.at, 1000000);
  const summary = await threadDoc();
  assert.equal(summary.comment_count, 1);
  assert.equal(summary.latest_comments[0].text, "hola");
  assert.equal(summary.latest_comments[0].id, result.id);
  assert.equal(summary.expires_at.toMillis(), graceAfter(night));
  const stored = (await db.doc(
      `night_threads/A_${T}/comments/${result.id}`).get()).data();
  assert.equal(stored.uid, "B");
  assert.equal(stored.username, "bobby");
  assert.equal(stored.expires_at.toMillis(), graceAfter(night));
  const limit = (await db.doc(`night_threads/A_${T}/limits/B`).get()).data();
  assert.equal(limit.expires_at.toMillis(), graceAfter(night));
});

test("interactions: comments keep the reaction fields on the summary", async () => {
  await commentsSetup();
  await react("B", "beer");
  await comment("C", "nice");
  const summary = await threadDoc();
  assert.equal(summary.reactions.beer, 1);
  assert.deepEqual(summary.reactors, ["B"]);
  assert.equal(summary.comment_count, 1);
  await react("C", "water");
  assert.equal((await threadDoc()).comment_count, 1);
  assert.equal((await threadDoc()).latest_comments.length, 1);
});

test("interactions: empty, long and link comments are rejected", async () => {
  await commentsSetup();
  await assert.rejects(comment("B", "   "),
      invalid("Write a comment first."));
  await assert.rejects(comment("B", null),
      invalid("Write a comment first."));
  await assert.rejects(comment("B", "x".repeat(201)),
      invalid("Comments are 200 characters at most."));
  await comment("B", "x".repeat(200));
  for (const text of ["see https://x.io", "go to www.foo"]) {
    await assert.rejects(comment("C", text, {now: 5000000}),
        invalid("Links aren't allowed in comments."));
  }
});

test("interactions: ordinary chat with dots is not mistaken for a link", async () => {
  await commentsSetup();
  let now = 0;
  for (const text of ["jaja.Me voy", "genial.Co", "ya.us", "ya pide agua.jaja",
    "foo.com now"]) {
    now += 5000;
    assert.equal((await comment("B", text, {now})).text, text);
  }
});

test("interactions: comments are rate limited per person per night", async () => {
  await commentsSetup();
  await comment("B", "one", {now: 0});
  await assert.rejects(comment("B", "two", {now: 1000}),
      (e) => e.code === "resource-exhausted" &&
          e.message === "Slow down a little.");
  await comment("B", "two", {now: 3000});
  await comment("C", "other person", {now: 3500});
  for (let i = 2; i < 50; i++) await comment("B", `c${i}`, {now: i * 3000});
  await assert.rejects(comment("B", "again", {now: 50 * 3000}),
      (e) => e.code === "resource-exhausted" &&
          e.message === "That's the comment limit for this night.");
});

test("interactions: owner may comment, ex-friends and blocked people may not", async () => {
  await commentsSetup();
  await comment("A", "my night");
  await claim("X", "xavier");
  await assert.rejects(comment("X", "hi"),
      (e) => e.code === "permission-denied");
  await db.doc("blocks/A/blocked/C").set({uid: "C", created_at: 1});
  await assert.rejects(comment("C", "hi"),
      (e) => e.code === "permission-denied");
  await assert.rejects(comment("B", "hi", {startedAt: T + 1}),
      (e) => e.code === "not-found");
});

test("interactions: comment pushes go to the owner and earlier commenters", async () => {
  await commentsSetup();
  const {calls, notify} = makeNotify();
  const payload = (from, text) => ({
    from, owner: "A", ownerName: "alice", startedAt: T, text,
  });
  await comment("B", "first", {notify, now: 0});
  assert.deepEqual(calls, [["A", "comment", payload("bobby", "first")]]);
  calls.length = 0;
  // Recipients are pushed in parallel, so calls arrive in any order.
  const byRecipient = (list) =>
    [...list].sort((a, b) => a[0].localeCompare(b[0]));
  await comment("C", "second", {notify, now: 5000});
  assert.deepEqual(byRecipient(calls), [
    ["A", "comment", payload("carla", "second")],
    ["B", "reply", payload("carla", "second")],
  ]);
  calls.length = 0;
  await comment("A", "third", {notify, now: 10000});
  assert.deepEqual(byRecipient(calls), [
    ["B", "reply", payload("alice", "third")],
    ["C", "reply", payload("alice", "third")],
  ]);
  calls.length = 0;
  await comment("B", "fourth", {notify, now: 15000});
  assert.deepEqual(byRecipient(calls).map((c) => [c[0], c[1]]),
      [["A", "comment"], ["C", "reply"]]);
});

test("interactions: mentions are deduped and limited to viewers", async () => {
  await commentsSetup();
  await claim("Z", "zed");
  const {calls, notify} = makeNotify();
  await comment("B", "earlier", {notify, now: 0});
  calls.length = 0;
  const result = await comment("C", "@bobby @bobby @zed @carla hey",
      {notify, now: 5000});
  assert.deepEqual(result.mentions, [{uid: "B", username: "bobby"}]);
  // Recipients are pushed in parallel, so sort before comparing.
  assert.deepEqual(
      [...calls].sort((a, b) => a[0].localeCompare(b[0]))
          .map((c) => [c[0], c[1]]),
      [["A", "comment"], ["B", "mention"]]);
  const stored = (await db.doc(
      `night_threads/A_${T}/comments/${result.id}`).get()).data();
  assert.deepEqual(stored.mentions, [{uid: "B", username: "bobby"}]);
});

test("interactions: a mention followed by punctuation still resolves", async () => {
  await commentsSetup();
  const {calls, notify} = makeNotify();
  const result = await comment("C", "thanks @bobby. and @alice_ too",
      {notify, now: 0});
  assert.deepEqual(result.mentions, [
    {uid: "B", username: "bobby"},
    {uid: "A", username: "alice"},
  ]);
  assert.deepEqual(
      [...calls].sort((a, b) => a[0].localeCompare(b[0]))
          .map((c) => [c[0], c[1]]),
      [["A", "comment"], ["B", "mention"]]);
  // A name that only exists with the trailing dot stripped below three
  // characters, or not at all, is still nobody.
  const none = await comment("C", "hi @bo. and @nobody_", {now: 5000});
  assert.deepEqual(none.mentions, []);
});

test("interactions: a name glued to a word or too long is no mention", async () => {
  await commentsSetup();
  await claim("L", "abcdefghijklmnopqrst");
  await befriend("A", "L");
  const {calls, notify} = makeNotify();
  const glued = await comment("B", "ping bob@carla thanks", {notify, now: 0});
  assert.deepEqual(glued.mentions, []);
  assert.ok(!calls.some(([to, kind]) => to === "C" && kind === "mention"));
  const long = await comment("B", "@abcdefghijklmnopqrstuvwxy hi",
      {now: 5000});
  assert.deepEqual(long.mentions, []);
  // A 20-character name on its own, or ending a sentence, still resolves.
  const exact = await comment("B", "hi @abcdefghijklmnopqrst",
      {now: 10000});
  assert.deepEqual(exact.mentions.map((m) => m.username),
      ["abcdefghijklmnopqrst"]);
  const dotted = await comment("B", "hi @abcdefghijklmnopqrst.",
      {now: 15000});
  assert.deepEqual(dotted.mentions.map((m) => m.username),
      ["abcdefghijklmnopqrst"]);
  // But a dot leading into more name characters makes it too long.
  const longer = await comment("B", "hi @abcdefghijklmnopqrst.x",
      {now: 20000});
  assert.deepEqual(longer.mentions, []);
});

test("interactions: path ids that aren't plain ids are invalid-argument", async () => {
  await commentsSetup();
  const invalid = (e) => e.code === "invalid-argument";
  for (const owner of ["..", ".", "a/b", "A_1", "", 7]) {
    await assert.rejects(interactions.getNightThread({db, uid: "B",
      data: {owner, startedAt: T}}), invalid);
    await assert.rejects(react("B", "beer", {owner}), invalid);
    await assert.rejects(comment("B", "hi", {owner}), invalid);
  }
  for (const commentId of ["..", "a.b", "x".repeat(129)]) {
    await assert.rejects(interactions.deleteComment({db, uid: "B",
      data: {owner: "A", startedAt: T, commentId}}), invalid);
  }
  for (const targetUid of ["..", "a.b"]) {
    await assert.rejects(social.blockUser({db, uid: "B",
      data: {targetUid}}), invalid);
  }
});

test("interactions: mentioning the owner still sends the owner a comment push", async () => {
  await commentsSetup();
  const {calls, notify} = makeNotify();
  await comment("B", "hey @alice", {notify, now: 0});
  assert.deepEqual(calls.map((c) => [c[0], c[1]]), [["A", "comment"]]);
});

test("interactions: pushes skip ex-friends and blocked people", async () => {
  await commentsSetup();
  const {calls, notify} = makeNotify();
  await comment("B", "earlier", {notify, now: 0});
  await comment("C", "earlier too", {notify, now: 5000});
  calls.length = 0;
  await db.doc("friendships/A/friends/B").delete();
  await db.doc("blocks/C/blocked/A").set({uid: "A", created_at: 1});
  await comment("A", "later", {notify, now: 10000});
  assert.deepEqual(calls, []);
});

test("interactions: a failing comment push does not undo the comment", async () => {
  await commentsSetup();
  const original = console.error;
  console.error = () => {};
  try {
    const notify = async () => {
      throw new Error("push down");
    };
    const result = await comment("B", "still here", {notify});
    assert.equal(result.text, "still here");
  } finally {
    console.error = original;
  }
  assert.equal((await threadDoc()).comment_count, 1);
});

test("interactions: authors and the owner delete comments, others cannot", async () => {
  await commentsSetup();
  const first = await comment("B", "one", {now: 0});
  const second = await comment("C", "two", {now: 5000});
  const third = await comment("B", "three", {now: 10000});
  const fourth = await comment("C", "four", {now: 15000});
  await claim("D", "dina");
  await befriend("A", "D");
  await assert.rejects(uncomment("D", first.id),
      (e) => e.code === "permission-denied");
  await assert.rejects(uncomment("B", second.id),
      (e) => e.code === "permission-denied");
  assert.deepEqual(await uncomment("B", first.id), {status: "deleted"});
  let summary = await threadDoc();
  assert.equal(summary.comment_count, 3);
  assert.deepEqual(summary.latest_comments.map((c) => c.id),
      [second.id, third.id, fourth.id]);
  assert.deepEqual(await uncomment("A", fourth.id), {status: "deleted"});
  summary = await threadDoc();
  assert.equal(summary.comment_count, 2);
  assert.deepEqual(summary.latest_comments.map((c) => c.id),
      [second.id, third.id]);
  assert.equal(await exists(`night_threads/A_${T}/comments/${fourth.id}`),
      false);
  await assert.rejects(uncomment("A", fourth.id),
      (e) => e.code === "not-found");
  await uncomment("A", second.id);
  await uncomment("A", third.id);
  summary = await threadDoc();
  assert.equal(summary.comment_count, 0);
  assert.deepEqual(summary.latest_comments, []);
});

test("interactions: the thread is oldest first and hides blocks both ways", async () => {
  await commentsSetup();
  await claim("D", "dina");
  await befriend("A", "D");
  await db.doc("blocks/D/blocked/C").set({uid: "C", created_at: 1});
  await comment("B", "b1", {now: 0});
  await comment("C", "c1", {now: 5000});
  await comment("D", "d1", {now: 10000});
  await react("B", "beer", {now: 1});
  await react("C", "water", {now: 2});
  await react("D", "water", {now: 3});

  const mine = await thread("B");
  assert.deepEqual(mine.comments.map((c) => c.text), ["b1", "c1", "d1"]);
  assert.deepEqual(mine.reactions.map((r) => r.emoji),
      ["beer", "water", "water"]);
  assert.deepEqual(Object.keys(mine.comments[0]).sort(),
      ["at", "id", "mentions", "text", "uid", "username"]);
  assert.deepEqual(Object.keys(mine.reactions[0]).sort(),
      ["at", "emoji", "uid", "username"]);

  const dinas = await thread("D");
  assert.deepEqual(dinas.comments.map((c) => c.text), ["b1", "d1"]);
  assert.deepEqual(dinas.reactions.map((r) => r.uid), ["B", "D"]);
  const carlas = await thread("C");
  assert.deepEqual(carlas.comments.map((c) => c.text), ["b1", "c1"]);
  assert.deepEqual(carlas.reactions.map((r) => r.uid), ["B", "C"]);

  await claim("X", "xavier");
  await assert.rejects(thread("X"), (e) => e.code === "permission-denied");
});

test("interactions: a thread outlives the expiry it was first written with", async () => {
  await commentsSetup();
  const hour = 3600 * 1000;
  await react("B", "beer");
  const first = await comment("B", "early", {now: Date.now()});
  // The night goes on: every drink pushes its expiry later.
  await seedSharedNight("A", {expires_at: inMs(30 * hour)});
  const night = (await db.doc("shared_nights/A").get()).data();
  // Past the expiry the first writes copied, the night is still live.
  const later = Date.now() + 2 * hour;
  await react("C", "water", {now: later});
  const second = await comment("C", "later", {now: later});
  let summary = await threadDoc();
  assert.deepEqual(summary.reactions, {beer: 1, water: 1});
  assert.equal(summary.comment_count, 2);
  assert.equal(summary.expires_at.toMillis(), graceAfter(night));
  // Re-sending a reaction made before the move keeps it, never counts it
  // twice; removing it takes it off.
  assert.deepEqual(await react("B", "beer", {now: later}), {emoji: "beer"});
  assert.deepEqual((await threadDoc()).reactions, {beer: 1, water: 1});
  assert.deepEqual(await react("B", null, {now: later}), {emoji: null});
  summary = await threadDoc();
  assert.deepEqual(summary.reactions, {beer: 0, water: 1});
  const read = await interactions.getNightThread({db, uid: "B",
    data: {owner: "A", startedAt: T}, now: later});
  assert.deepEqual(read.comments.map((c) => c.id), [first.id, second.id]);
});

// interactions: reporting a comment
const reportComment = (uid, data) => reportUser({db, uid,
  data: {kind: "comment", owner: "A", startedAt: T, ...data}});

test("interactions: reporting a comment stores a copy of it", async () => {
  await commentsSetup();
  const said = await comment("C", "something rude", {now: 0});
  const logged = [];
  const original = console.error;
  console.error = (...args) => logged.push(args);
  try {
    assert.deepEqual(
        await reportComment("B", {targetUid: "C", commentId: said.id}),
        {status: "reported"});
  } finally {
    console.error = original;
  }
  const reports = await db.collection("reports").get();
  assert.equal(reports.size, 1);
  const report = reports.docs[0].data();
  assert.equal(report.reporter, "B");
  assert.equal(report.target_uid, "C");
  assert.equal(report.kind, "comment");
  const copy = {
    id: said.id, night: `A_${T}`, uid: "C", username: "carla",
    text: "something rude",
  };
  assert.deepEqual(report.comment, copy);
  const line = logged.find((args) => args[0] === "SOCIAL_REPORT");
  assert.deepEqual(line[1].comment, copy);
  // The owner may report a comment on their own night too.
  await reportComment("A", {targetUid: "C", commentId: said.id});
  assert.equal(await countDocs("reports"), 2);
});

test("interactions: a comment report must match a visible comment", async () => {
  await commentsSetup();
  const said = await comment("C", "hey", {now: 0});
  const fails = (uid, data, code) =>
    assert.rejects(reportComment(uid, data), (e) => e.code === code);
  // Not that person's comment, or no such comment.
  await fails("B", {targetUid: "A", commentId: said.id}, "not-found");
  await fails("B", {targetUid: "C", commentId: "nope"}, "not-found");
  // Bad references.
  await fails("B", {targetUid: "C", commentId: "a/b"}, "invalid-argument");
  await fails("B", {targetUid: "C"}, "invalid-argument");
  await fails("B", {targetUid: "C", commentId: said.id, startedAt: "x"},
      "invalid-argument");
  // Someone who can't see the night, or a night that is gone.
  await claim("X", "xavier");
  await fails("X", {targetUid: "C", commentId: said.id}, "permission-denied");
  await fails("B", {targetUid: "C", commentId: said.id, startedAt: T + 1},
      "not-found");
  await seedSharedNight("A", {expires_at: inMs(-60 * 1000)});
  await fails("B", {targetUid: "C", commentId: said.id}, "not-found");
  assert.equal(await countDocs("reports"), 0);
});

test("interactions: reporting a comment on a photo thread", async () => {
  await commentsSetup();
  await seedPostedPhoto();
  const said = await interactions.addComment({db, uid: "C",
    data: {owner: "A", startedAt: T, photoId: P1, text: "rude on a photo"},
    notify: makeNotify().notify, now: 1000000});
  assert.deepEqual(
      await reportComment("B",
          {targetUid: "C", commentId: said.id, photoId: P1}),
      {status: "reported"});
  const reports = await db.collection("reports").get();
  assert.equal(reports.docs[0].data().comment.night, `A_${T}_${P1}`);
  assert.equal(reports.docs[0].data().comment.text, "rude on a photo");
  const fails = (data, code, message) => assert.rejects(
      reportComment("B", {targetUid: "C", commentId: said.id, ...data}),
      (e) => e.code === code && (!message || e.message === message));
  // The comment isn't in the night's own thread.
  await fails({}, "not-found", "That comment is already gone.");
  await fails({photoId: "a/b"}, "invalid-argument");
  await fails({photoId: "photoTwo2"}, "not-found",
      "This photo is no longer available.");
  assert.equal(await countDocs("reports"), 1);
});

test("reportUser: a post report keeps a copy of the photo files", async () => {
  await commentsSetup();
  await seedPostedPhoto();
  const copies = [];
  const tokensCleared = [];
  const bucket = {file: (name) => ({
    name, copy: async (dest) => copies.push([name, dest.name]),
    setMetadata: async (value) => tokensCleared.push([name, value]),
  })};
  assert.deepEqual(await reportUser({db, bucket, uid: "B",
    data: {kind: "post", targetUid: "A", startedAt: T, photoId: P1}}),
  {status: "reported"});
  const reports = await db.collection("reports").get();
  const stored = reports.docs[0].data();
  assert.equal(stored.kind, "post");
  assert.equal(stored.post.photo_id, P1);
  assert.equal(stored.post.main_copy, `reports/photos/${reports.docs[0].id}/main.jpg`);
  assert.deepEqual(copies.map((c) => c[1]),
      [`reports/photos/${reports.docs[0].id}/main.jpg`]);
  assert.deepEqual(tokensCleared, [[
    `reports/photos/${reports.docs[0].id}/main.jpg`,
    {metadata: {firebaseStorageDownloadTokens: null}},
  ]]);
  assert.equal(stored.post_copy_expires_at,
      stored.created_at + 30 * 24 * 3600 * 1000);
  // One report per reporter and photo: a repeat copies nothing again.
  assert.equal(reports.docs[0].id, `B_A_${T}_${P1}`);
  assert.deepEqual(await reportUser({db, bucket, uid: "B",
    data: {kind: "post", targetUid: "A", startedAt: T, photoId: P1}}),
  {status: "reported"});
  assert.equal(await countDocs("reports"), 1);
  assert.equal(copies.length, 1);
});

const nightPhotos = require("../night-photos");

test("night photos: the sweep drops a post report's fields after 30 days", async () => {
  const DAY = 24 * 3600 * 1000;
  const now = Date.now();
  const post = {photo_id: P1, main_copy: "reports/photos/r/main.jpg"};
  await db.doc("reports/old").set({kind: "post", created_at: now - 31 * DAY,
    target_uid: "A", post, post_copy_expires_at: now - DAY});
  await db.doc("reports/new").set({kind: "post", created_at: now - 29 * DAY,
    target_uid: "A", post, post_copy_expires_at: now + DAY});
  await db.doc("reports/talk").set({kind: "comment",
    created_at: now - 31 * DAY, target_uid: "A", comment: {text: "hi"}});
  await nightPhotos.sweepNightPhotos({
    db, bucket: {getFiles: async () => [[]]}, now,
  });
  const read = async (id) => (await db.doc(`reports/${id}`).get()).data();
  // Both go, so the cleared report never matches the sweep's query again.
  assert.deepEqual(await read("old"),
      {kind: "post", created_at: now - 31 * DAY, target_uid: "A"});
  assert.deepEqual((await read("new")).post, post);
  assert.deepEqual((await read("talk")).comment, {text: "hi"});
  // The sweep left its cursor: nothing to resume.
  assert.deepEqual((await db.doc("sweeps/night_photos").get()).data(),
      {after: null});
});

test("night photos: the sweep deletes the files of a night no longer visible", async () => {
  const now = Date.now();
  const id = "AbCdEfGhIjKlMnOpQrSt";
  // Night T is A's live night; night T - 1000 left no unexpired trace.
  await seedSharedNight("A");
  await db.doc(`shared_nights/A/ended/${T - 1000}`).set({
    started_at: T - 1000, expires_at: inMs(-60 * 1000),
  });
  for (const started of [T, T - 1000]) {
    await db.doc(`night_photos/A/nights/${started}/photos/${id}`)
        .set({taken_at: started, expires_at: inMs(3600 * 1000)});
  }
  const deleted = [];
  const file = (name) => ({
    name, metadata: {timeCreated: new Date(now - 60 * 1000).toISOString()},
    delete: async () => deleted.push(name),
  });
  const files = [
    file(`night_photos/A/${T}/${id}_main.jpg`),
    file(`night_photos/A/${T - 1000}/${id}_main.jpg`),
    file(`night_photos/A/${T - 1000}/${id}_inset.jpg`),
  ];
  const bucket = {getFiles: async ({prefix}) =>
    [prefix === "night_photos/" ? files : [], null]};
  await nightPhotos.sweepNightPhotos({db, bucket, now});
  assert.deepEqual(deleted, [
    `night_photos/A/${T - 1000}/${id}_main.jpg`,
    `night_photos/A/${T - 1000}/${id}_inset.jpg`,
  ]);
});

// night photos: posting, with a fake bucket and SafeSearch
const POST_ID = "AbCdEfGhIjKlMnOpQrSt";
const POST_JPEG = Buffer.concat([
  Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 7),
]).toString("base64");
const postBucket = () => {
  const saved = [];
  return {
    saved,
    name: "demo-siptrack.appspot.com",
    file: (name) => ({save: async () => saved.push(name)}),
  };
};
const postPhoto = (data, {bucket = postBucket(), now = Date.now()} = {}) =>
  nightPhotos.postNightPhoto({
    db, bucket, uid: "A", now,
    data: {
      photoId: POST_ID, startedAt: T, takenAt: now - 1000,
      mainJpegBase64: POST_JPEG, drinkNumber: 1, ...data,
    },
    safeSearch: async () => ({
      adult: "VERY_UNLIKELY", violence: "VERY_UNLIKELY", racy: "UNLIKELY",
    }),
  });
const POST_PATH = `night_photos/A/nights/${T}/photos/${POST_ID}`;

test("night photos: a post is stored once, however often it is sent", async () => {
  await claim("A", "alice");
  await seedSharedNight("A");
  const now = Date.now();
  const bucket = postBucket();
  const post = await postPhoto({}, {bucket, now});
  assert.equal(post.id, POST_ID);
  assert.deepEqual(bucket.saved, [`night_photos/A/${T}/${POST_ID}_main.jpg`]);
  assert.equal(await exists(POST_PATH), true);
  const again = postBucket();
  assert.deepEqual(await postPhoto({}, {bucket: again, now: now + 1000}), post);
  assert.deepEqual(again.saved, []);
  const counter = (await db.doc(`night_photos/A/nights/${T}`).get()).data();
  assert.equal(counter.count, 1);
  // The caller's own doc holds the gap and window, TTL'd after 48 h.
  const user = (await db.doc("night_photos/A").get()).data();
  assert.equal(user.window_attempts, 1);
  assert.equal(user.expires_at.toMillis(),
      user.window_start + 48 * 3600 * 1000);
});

test("night photos: an offline photo follows its night to the ended copy", async () => {
  await claim("A", "alice");
  const now = Date.now();
  const MIN = 60 * 1000;
  // The main doc moved on to a newer night; the ended copy keeps this one.
  await seedSharedNight("A", {started_at: T + 1000});
  const copyExpires = inMs(2 * 3600 * 1000);
  await db.doc(`shared_nights/A/ended/${T}`).set({
    started_at: T, ended_at: now - 5 * MIN, last_drink_at: T,
    samples: [], drinks: [], expires_at: copyExpires,
  });
  await postPhoto({takenAt: now - 6 * MIN}, {now});
  const stored = (await db.doc(POST_PATH).get()).data();
  assert.equal(stored.expires_at.toMillis(),
      copyExpires.toMillis() + 48 * 3600 * 1000);
  const fails = (data, code, message) => assert.rejects(
      postPhoto({photoId: "ZyXwVuTsRqPoNmLkJiHg", ...data},
          {now: now + 10 * 1000}),
      (e) => e.code === code && e.message === message);
  // Taken more than a minute after the night ended.
  await fails({takenAt: now - 3 * MIN}, "out-of-range", "This night is over.");
  // The main doc holds the night but it expired.
  await db.doc(`shared_nights/A/ended/${T}`).delete();
  await seedSharedNight("A", {expires_at: inMs(-MIN)});
  await fails({}, "out-of-range", "This night is over.");
  // No trace of the night at all.
  await db.doc("shared_nights/A").delete();
  await fails({}, "failed-precondition", "Start a night to post.");
});

test("night photos: a delete during a post wins", async () => {
  await claim("A", "alice");
  await seedSharedNight("A");
  const night = (await db.doc("shared_nights/A").get()).data();
  const now = Date.now();
  const OTHER = "ZyXwVuTsRqPoNmLkJiHg";
  const removed = [];
  const fileBucket = (onSave = async () => {}) => ({
    name: "demo-siptrack.appspot.com",
    file: (name) => ({
      save: async () => onSave(),
      delete: async () => removed.push(name),
    }),
  });
  const deletePhoto = (photoId) => nightPhotos.deleteNightPhoto({
    db, bucket: fileBucket(), uid: "A", data: {startedAt: T, photoId}, now,
  });
  const post = (photoId, {bucket, safeSearch, at}) =>
    nightPhotos.postNightPhoto({
      db, bucket, uid: "A", now: at,
      data: {photoId, startedAt: T, takenAt: now - 1000,
        mainJpegBase64: POST_JPEG, drinkNumber: 1},
      safeSearch,
    });
  const clean = {
    adult: "VERY_UNLIKELY", violence: "VERY_UNLIKELY", racy: "UNLIKELY",
  };
  const deleted = (e) => e.code === "out-of-range" &&
    e.message === "This photo was deleted.";

  // Deleted while SafeSearch runs: nothing is stored.
  await assert.rejects(post(POST_ID, {
    bucket: fileBucket(), at: now,
    safeSearch: async () => {
      await deletePhoto(POST_ID);
      return clean;
    },
  }), deleted);
  assert.equal(await exists(POST_PATH), false);
  const tomb = (await db.doc(
      `night_photos/A/nights/${T}/deleted/${POST_ID}`).get()).data();
  assert.equal(tomb.deleted_at, now);
  assert.equal(tomb.expires_at.toMillis(),
      night.expires_at.toMillis() + 48 * 3600 * 1000);
  // A retry of it is refused too.
  await assert.rejects(post(POST_ID, {
    bucket: fileBucket(), at: now + 10000, safeSearch: async () => clean,
  }), deleted);

  // Deleted during the upload (the delete finds no doc yet): the post takes
  // itself back once its doc is written.
  await assert.rejects(post(OTHER, {
    bucket: fileBucket(() => deletePhoto(OTHER)), at: now + 20000,
    safeSearch: async () => clean,
  }), deleted);
  assert.equal(await exists(`night_photos/A/nights/${T}/photos/${OTHER}`),
      false);
  assert.ok(removed.includes(`night_photos/A/${T}/${OTHER}_main.jpg`));
  const counter = (await db.doc(`night_photos/A/nights/${T}`).get()).data();
  assert.equal(counter.attempts, 2);
  assert.equal(counter.count, 1);

  // No client reads a tombstone, not even the owner's.
  const owner = env.authenticatedContext("A").firestore();
  await assertFails(getDoc(doc(owner,
      `night_photos/A/nights/${T}/deleted/${POST_ID}`)));
  await assertFails(getDocs(collection(owner,
      `night_photos/A/nights/${T}/deleted`)));
});

// interactions: thread pushes and notification prefs
const threadPushes = (result = {status: 200, reason: ""}) => {
  const sent = [];
  const notify = interactions.notifyThread({
    db,
    send: async (environment, token, payload) => {
      sent.push({environment, token, payload});
      return result;
    },
  });
  return {sent, notify};
};
const tokenForA = () => registerPushToken({db, uid: "A",
  data: {token: PUSH_TOKEN, environment: "production", features: ["threads"]}});
const ON_OLIVES = {from: "bobby", owner: "O", ownerName: "olive", startedAt: T};

test("interactions: notifyThread copy and route", async () => {
  await tokenForA();
  const {sent, notify} = threadPushes();
  await notify("A", "reaction", {...ON_OLIVES, emoji: "🍻", others: 0});
  await notify("A", "reaction", {...ON_OLIVES, emoji: "🍻", others: 1});
  await notify("A", "reaction", {...ON_OLIVES, emoji: "🔥", others: 4});
  await notify("A", "comment", {...ON_OLIVES, text: "nice one"});
  await notify("A", "reply", {...ON_OLIVES, text: "same"});
  await notify("A", "reply", {...ON_OLIVES, from: "olive", text: "thanks"});
  await notify("A", "mention", {...ON_OLIVES, text: "@alice look"});
  await notify("A", "comment", {...ON_OLIVES, text: "y".repeat(80)});
  await notify("A", "comment", {...ON_OLIVES, text: "x".repeat(81)});
  await notify("A", "comment", {...ON_OLIVES, text: "🍻".repeat(81)});
  const push = (body) => ({
    environment: "production",
    token: PUSH_TOKEN,
    payload: {
      aps: {"alert": {body}, "sound": "default", "thread-id": `O_${T}`},
      route: "thread",
      owner: "O",
      started_at: T,
    },
  });
  assert.deepEqual(sent, [
    push("@bobby reacted 🍻 to your night"),
    push("@bobby and 1 other reacted to your night"),
    push("@bobby and 4 others reacted to your night"),
    push("@bobby commented: nice one"),
    push("@bobby on @olive's night: same"),
    push("@olive replied on their night: thanks"),
    push("@bobby mentioned you on @olive's night: @alice look"),
    push(`@bobby commented: ${"y".repeat(80)}`),
    push(`@bobby commented: ${"x".repeat(79)}…`),
    push(`@bobby commented: ${"🍻".repeat(79)}…`),
  ]);
  await assert.rejects(notify("A", "poke", ON_OLIVES), /unknown/);
});

test("interactions: notifyThread does nothing without a token", async () => {
  const {sent, notify} = threadPushes();
  await notify("A", "comment", {...ON_OLIVES, text: "hi"});
  assert.deepEqual(sent, []);
});

test("interactions: an app without the threads feature gets no thread push", async () => {
  const every = [
    ["reaction", {...ON_OLIVES, emoji: "🍻", others: 0}],
    ["comment", {...ON_OLIVES, text: "hi"}],
    ["reply", {...ON_OLIVES, text: "hi"}],
    ["mention", {...ON_OLIVES, text: "hi"}],
  ];
  // An older app sends no features at all.
  for (const data of [{}, {features: []}]) {
    await registerPushToken({db, uid: "A",
      data: {token: PUSH_TOKEN, environment: "production", ...data}});
    const {sent, notify} = threadPushes();
    for (const [kind, payload] of every) await notify("A", kind, payload);
    assert.deepEqual(sent, []);
    // Friend-request pushes still reach it.
    const requests = [];
    await notifyFromPushTokens({
      db, send: async (environment, token, payload) => {
        requests.push(payload.route);
        return {status: 200, reason: ""};
      },
    })("A", "request", "bobby");
    assert.deepEqual(requests, ["friends"]);
  }
});

test("interactions: a dead token is removed by a thread push", async () => {
  await tokenForA();
  const {notify} = threadPushes({status: 410, reason: "Unregistered"});
  await notify("A", "comment", {...ON_OLIVES, text: "hi"});
  assert.equal(await exists("push_tokens/A"), false);
});

test("interactions: prefs off skips the push", async () => {
  await tokenForA();
  const every = [
    ["reaction", {...ON_OLIVES, emoji: "🍻", others: 0}],
    ["comment", {...ON_OLIVES, text: "hi"}],
    ["reply", {...ON_OLIVES, text: "hi"}],
    ["mention", {...ON_OLIVES, text: "hi"}],
  ];
  const kindsSent = async () => {
    const {sent, notify} = threadPushes();
    const kinds = [];
    for (const [kind, payload] of every) {
      const before = sent.length;
      await notify("A", kind, payload);
      if (sent.length > before) kinds.push(kind);
    }
    return kinds;
  };

  // Missing doc, missing keys and explicit true all mean on.
  assert.deepEqual(await kindsSent(), every.map(([kind]) => kind));
  await db.doc("notification_prefs/A").set({});
  assert.deepEqual(await kindsSent(), every.map(([kind]) => kind));
  await db.doc("notification_prefs/A")
      .set({reactions: true, comments: true, replies: true});
  assert.deepEqual(await kindsSent(), every.map(([kind]) => kind));

  await db.doc("notification_prefs/A").set({reactions: false});
  assert.deepEqual(await kindsSent(), ["comment", "reply", "mention"]);
  await db.doc("notification_prefs/A").set({comments: false});
  assert.deepEqual(await kindsSent(), ["reaction", "reply", "mention"]);
  // Mentions obey the replies switch.
  await db.doc("notification_prefs/A").set({replies: false});
  assert.deepEqual(await kindsSent(), ["reaction", "comment"]);
  await db.doc("notification_prefs/A")
      .set({reactions: false, comments: false, replies: false});
  assert.deepEqual(await kindsSent(), []);
});

// interactions: cleanup when a shared night is deleted
test("interactions: deleteThreadsFor removes the owner's threads whole", async () => {
  await commentsSetup();
  await react("B", "beer");
  await comment("C", "hi");
  await db.doc("night_threads/A_5").set({owner: "A", started_at: 5});
  await db.doc("night_threads/A_5/comments/old").set({uid: "B"});
  await db.doc(`night_threads/C_${T}`).set({owner: "C", started_at: T});
  await db.doc(`night_threads/C_${T}/comments/x`).set({uid: "A"});
  await db.doc(`night_threads/C_${T}/reactions/A`).set({uid: "A"});
  assert.equal(await countDocs(`night_threads/A_${T}/limits`), 1);

  await interactions.deleteThreadsFor({db, uid: "A"});

  for (const gone of [`night_threads/A_${T}`, "night_threads/A_5"]) {
    assert.equal(await exists(gone), false, gone);
    for (const sub of ["reactions", "comments", "limits"]) {
      assert.equal(await countDocs(`${gone}/${sub}`), 0, `${gone}/${sub}`);
    }
  }
  // Someone else's night, even one A took part in, is untouched.
  for (const kept of [`night_threads/C_${T}`,
    `night_threads/C_${T}/comments/x`, `night_threads/C_${T}/reactions/A`]) {
    assert.equal(await exists(kept), true, kept);
  }
});

test("interactions: deleteThreadsFor with no threads is a no-op", async () => {
  await interactions.deleteThreadsFor({db, uid: "nobody"});
});

test("interactions: deleteThreadOfNight removes only the deleted night's thread", async () => {
  await commentsSetup();
  await react("B", "beer");
  await comment("C", "hi");
  // An earlier night of A's, still on feeds through its ended copy.
  await db.doc("night_threads/A_5").set({owner: "A", started_at: 5});
  await db.doc("night_threads/A_5/comments/old").set({uid: "B"});

  // As the trigger sees it: the doc is already gone.
  const night = (await db.doc("shared_nights/A").get()).data();
  await db.doc("shared_nights/A").delete();
  await interactions.deleteThreadOfNight({db, uid: "A", night});

  assert.equal(await exists(`night_threads/A_${T}`), false);
  for (const sub of ["reactions", "comments", "limits"]) {
    assert.equal(await countDocs(`night_threads/A_${T}/${sub}`), 0, sub);
  }
  assert.equal(await exists("night_threads/A_5"), true);
  assert.equal(await exists("night_threads/A_5/comments/old"), true);
  // No old data (or no started_at) names no thread: nothing is deleted.
  await interactions.deleteThreadOfNight({db, uid: "A", night: undefined});
  await interactions.deleteThreadOfNight({db, uid: "A", night: {x: 1}});
  assert.equal(await exists("night_threads/A_5"), true);
});

const seedEndedCopy = (owner, startedAt, expiresIn = 3600 * 1000) =>
  db.doc(`shared_nights/${owner}/ended/${startedAt}`).set({
    started_at: startedAt, ended_at: startedAt + 1, last_drink_at: startedAt,
    samples: [], drinks: [], expires_at: inMs(expiresIn),
  });
const seedThreadDocs = async (key) => {
  await db.doc(`night_threads/${key}`).set({owner: "A", started_at: 1});
  await db.doc(`night_threads/${key}/comments/c1`).set({uid: "B"});
};

test("interactions: deleting the main doc keeps a thread its ended copy shows", async () => {
  // A ended night T (main doc + copy, friends reacted); a new incognito
  // night deletes the main doc still holding T.
  await seedSharedNight("A", {started_at: T, ended_at: T + 1});
  await seedEndedCopy("A", T);
  await seedThreadDocs(`A_${T}`);
  const night = (await db.doc("shared_nights/A").get()).data();
  await db.doc("shared_nights/A").delete();
  await interactions.deleteThreadOfNight({db, uid: "A", night});
  assert.equal(await exists(`night_threads/A_${T}`), true);
  assert.equal(await exists(`night_threads/A_${T}/comments/c1`), true);
  // An expired copy no longer shows it: the thread goes.
  await seedEndedCopy("A", T, -1000);
  await interactions.deleteThreadOfNight({db, uid: "A", night});
  assert.equal(await exists(`night_threads/A_${T}`), false);
  assert.equal(await countDocs(`night_threads/A_${T}/comments`), 0);
});

test("interactions: a retried cleanup keeps a night that came back", async () => {
  // Incognito on deleted the main doc; the cleanup failed and is retried
  // after incognito was turned off again: the night is live once more.
  await seedSharedNight("A");
  await seedThreadDocs(`A_${T}`);
  const night = (await db.doc("shared_nights/A").get()).data();
  await interactions.deleteThreadOfNight({db, uid: "A", night});
  assert.equal(await exists(`night_threads/A_${T}/comments/c1`), true);
  // Same for a deleted ended copy that is back.
  await db.doc("shared_nights/A").delete();
  await seedEndedCopy("A", T);
  await interactions.deleteThreadOfEndedCopy({db, uid: "A", started: `${T}`});
  assert.equal(await exists(`night_threads/A_${T}/comments/c1`), true);
});

test("interactions: deleting an ended copy takes its thread unless the main doc holds it", async () => {
  await seedThreadDocs(`A_${T}`);
  // The main doc is still night T: its card stays, so does the thread.
  await seedSharedNight("A", {started_at: T, ended_at: T + 1});
  await interactions.deleteThreadOfEndedCopy({db, uid: "A", started: `${T}`});
  assert.equal(await exists(`night_threads/A_${T}`), true);
  // The main doc moved on to night T + 10: the thread goes whole.
  await seedSharedNight("A", {started_at: T + 10});
  await seedThreadDocs(`A_${T + 10}`);
  await interactions.deleteThreadOfEndedCopy({db, uid: "A", started: `${T}`});
  assert.equal(await exists(`night_threads/A_${T}`), false);
  assert.equal(await countDocs(`night_threads/A_${T}/comments`), 0);
  assert.equal(await exists(`night_threads/A_${T + 10}`), true);
  // No main doc at all: also deleted; a malformed id deletes nothing.
  await db.doc("shared_nights/A").delete();
  await seedThreadDocs(`A_${T}`);
  await interactions.deleteThreadOfEndedCopy({db, uid: "A", started: `${T}`});
  assert.equal(await exists(`night_threads/A_${T}`), false);
  await interactions.deleteThreadOfEndedCopy({db, uid: "A", started: "x"});
  assert.equal(await exists(`night_threads/A_${T + 10}`), true);
});

test("interactions: an ended copy keeps a replaced night open to reactions", async () => {
  await commentsSetup();
  // A started a new night; night T survives only as its ended copy.
  const endedNight = {
    started_at: T, ended_at: T + 1, last_drink_at: T, samples: [],
    drinks: [], expires_at: inMs(3600 * 1000),
  };
  await db.doc(`shared_nights/A/ended/${T}`).set(endedNight);
  await seedSharedNight("A", {started_at: T + 10});
  assert.deepEqual(await react("B", "beer"), {emoji: "beer"});
  const summary = await threadDoc();
  assert.equal(summary.reactions.beer, 1);
  assert.equal(summary.expires_at.toMillis(),
      endedNight.expires_at.toMillis() + interactions.THREAD_GRACE_MS);
  assert.equal((await comment("C", "still here")).text, "still here");
  assert.equal((await thread("B")).comments.length, 1);
  // The owner's own night works the same way.
  assert.deepEqual(await react("A", "water"), {emoji: "water"});

  // Expired copy: gone, like an expired main doc.
  await db.doc(`shared_nights/A/ended/${T}`)
      .set({...endedNight, expires_at: inMs(-1000)});
  await assert.rejects(react("B", "water"), (e) => e.code === "not-found");
  // A copy of another night never stands in for this one.
  await db.doc(`shared_nights/A/ended/${T + 5}`)
      .set({...endedNight, started_at: T + 5});
  await assert.rejects(react("B", "water"), (e) => e.code === "not-found");
});

test("interactions: visibleNight prefers the main doc, then the ended copy", async () => {
  const now = Date.now();
  await seedSharedNight("A", {started_at: T});
  await db.doc(`shared_nights/A/ended/${T}`).set({
    started_at: T, ended_at: T + 1, last_drink_at: T, samples: [],
    drinks: [], expires_at: inMs(3600 * 1000), marker: "copy",
  });
  const main = await interactions.visibleNight({
    db, owner: "A", startedAt: T, now});
  assert.equal(main.marker, undefined);
  await seedSharedNight("A", {started_at: T + 10});
  const copy = await interactions.visibleNight({
    db, owner: "A", startedAt: T, now});
  assert.equal(copy.marker, "copy");
  assert.equal(await interactions.visibleNight({
    db, owner: "A", startedAt: T + 99, now}), null);
});

// --- Night threads and notification prefs rules ----------------------------
// Thread docs carry a TTL-only expires_at; visibility follows the shared
// night (NIGHT.started_at is 1, so alice's thread key is alice_1).
const seedThread = (owner, expires = futureTs()) =>
  env.withSecurityRulesDisabled(async (ctx) => {
    const fs = ctx.firestore();
    const key = `night_threads/${owner}_1`;
    await setDoc(doc(fs, key), {
      owner, started_at: 1, expires_at: expires, reactions: {beer: 2},
      comment_count: 1,
    });
    await setDoc(doc(fs, `${key}/comments/c1`),
        {uid: "bob", text: "hi", expires_at: expires});
    for (const uid of ["bob", "erin"]) {
      await setDoc(doc(fs, `${key}/reactions/${uid}`),
          {uid, emoji: "beer", expires_at: expires});
    }
    await setDoc(doc(fs, `${key}/limits/bob`), {count: 1, last_at: 1});
  });

test("thread rules: owner and friends get the summary and their own reaction", async () => {
  await seedFriendship("alice", "bob");
  await seedFriendship("alice", "erin");
  await seedFriendship("alice", "dave");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), "friendships/alice/friends/dave"));
  });
  await seedFriendship("carol", "alice");
  await seedNight("alice", futureTs());
  await seedThread("alice");
  const key = "night_threads/alice_1";

  for (const uid of ["alice", "bob", "erin"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(fs, key)));
    // Comments only come through getNightThread, which filters blocks.
    await assertFails(getDocs(collection(fs, `${key}/comments`)));
    await assertFails(getDoc(doc(fs, `${key}/comments/c1`)));
    await assertFails(getDocs(collection(fs, `${key}/reactions`)));
    await assertFails(getDoc(doc(fs, `${key}/limits/bob`)));
    await assertFails(getDocs(collection(fs, `${key}/limits`)));
  }
  // Each person reads only their own reaction doc, even the owner.
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, `${key}/reactions/bob`)));
  await assertFails(getDoc(doc(bob, `${key}/reactions/erin`)));
  const erin = env.authenticatedContext("erin").firestore();
  await assertSucceeds(getDoc(doc(erin, `${key}/reactions/erin`)));
  await assertFails(getDoc(doc(erin, `${key}/reactions/bob`)));
  const alice = env.authenticatedContext("alice").firestore();
  await assertFails(getDoc(doc(alice, `${key}/reactions/bob`)));
  // A missing reaction doc is readable, so the listener survives "none".
  await assertSucceeds(getDoc(doc(alice, `${key}/reactions/alice`)));

  // carol is a stranger to alice (friendship is directional), dave an
  // ex-friend.
  for (const [uid, fs] of [
    ["carol", env.authenticatedContext("carol").firestore()],
    ["dave", env.authenticatedContext("dave").firestore()],
    ["anon", env.unauthenticatedContext().firestore()],
  ]) {
    await assertFails(getDoc(doc(fs, key)));
    await assertFails(getDoc(doc(fs, `${key}/reactions/${uid}`)));
    await assertFails(getDocs(collection(fs, `${key}/comments`)));
    await assertFails(getDoc(doc(fs, `${key}/comments/c1`)));
  }
  // No listing threads, even for the owner.
  await assertFails(getDocs(collection(alice, "night_threads")));
});

test("thread rules: visibility follows the shared night, not the thread copy", async () => {
  await seedFriendship("alice", "bob");
  await seedNight("alice", futureTs());
  // The thread's own expires_at is long past (an old copy TTL hasn't
  // collected yet): it means nothing while the night is live.
  await seedThread("alice", pastTs());
  const key = "night_threads/alice_1";
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(fs, key)));
    await assertSucceeds(getDoc(doc(fs, `${key}/reactions/${uid}`)));
  }
  // A night nobody has reacted to yet has no summary; the feed card's
  // listener must not die on it.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), key));
  });
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(fs, key)));
  }
  const carol = env.authenticatedContext("carol").firestore();
  await assertFails(getDoc(doc(carol, key)));
});

test("thread rules: an expired, replaced or deleted night hides its thread", async () => {
  await seedFriendship("alice", "bob");
  await seedThread("alice");
  const key = "night_threads/alice_1";
  const hidden = async () => {
    for (const uid of ["alice", "bob"]) {
      const fs = env.authenticatedContext(uid).firestore();
      await assertFails(getDoc(doc(fs, key)));
      await assertFails(getDoc(doc(fs, `${key}/reactions/${uid}`)));
    }
  };
  // Expired, though the thread docs themselves are still live.
  await seedNight("alice", pastTs());
  await hidden();
  // A new night replaced it: its started_at no longer matches the key.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "shared_nights/alice"),
        {...NIGHT, started_at: 2, expires_at: futureTs()});
  });
  await hidden();
  // The night was deleted (incognito, deleted night or account).
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), "shared_nights/alice"));
  });
  await hidden();
  // A malformed key never matches a night.
  await seedNight("alice", futureTs());
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDoc(doc(bob, "night_threads/alice")));
  await assertFails(getDoc(doc(bob, "night_threads/alice_x")));
});

test("thread rules: an ended copy keeps a replaced night's thread visible", async () => {
  await seedFriendship("alice", "bob");
  await seedThread("alice");
  const key = "night_threads/alice_1";
  // A new night (started_at 2) has replaced night 1 in the main doc...
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "shared_nights/alice"),
        {...NIGHT, started_at: 2, expires_at: futureTs()});
  });
  // ...but night 1's ended copy is still within its 24 h.
  await seedEnded("alice", 1, futureTs());
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertSucceeds(getDoc(doc(fs, key)));
    await assertSucceeds(getDoc(doc(fs, `${key}/reactions/${uid}`)));
  }
  const carol = env.authenticatedContext("carol").firestore();
  await assertFails(getDoc(doc(carol, key)));
  // Once the copy expires (or is gone) the thread hides again.
  await seedEnded("alice", 1, pastTs());
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertFails(getDoc(doc(fs, key)));
  }
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), "shared_nights/alice/ended/1"));
  });
  const bob = env.authenticatedContext("bob").firestore();
  await assertFails(getDoc(doc(bob, key)));
});

test("thread rules: nobody writes a thread from a client", async () => {
  await seedFriendship("alice", "bob");
  await seedThread("alice", futureTs());
  const key = "night_threads/alice_1";
  for (const uid of ["alice", "bob"]) {
    const fs = env.authenticatedContext(uid).firestore();
    await assertFails(setDoc(doc(fs, key), {owner: "alice", started_at: 1}));
    await assertFails(updateDoc(doc(fs, key), {comment_count: 9}));
    await assertFails(deleteDoc(doc(fs, key)));
    await assertFails(setDoc(doc(fs, `${key}/comments/c9`),
        {uid, text: "forged"}));
    await assertFails(deleteDoc(doc(fs, `${key}/comments/c1`)));
    await assertFails(setDoc(doc(fs, `${key}/reactions/${uid}`),
        {uid, emoji: "fire"}));
    await assertFails(setDoc(doc(fs, `${key}/limits/${uid}`), {count: 0}));
    await assertFails(setDoc(doc(fs, `night_threads/${uid}_3`),
        {owner: uid, started_at: 3}));
  }
});

test("prefs rules: the owner reads and writes only the four switches", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  const ref = doc(alice, "notification_prefs/alice");
  await assertSucceeds(getDoc(ref));
  await assertSucceeds(setDoc(ref, {reactions: false}));
  await assertSucceeds(setDoc(ref,
      {reactions: true, comments: false, replies: true}));
  await assertSucceeds(updateDoc(ref, {replies: false}));
  await assertSucceeds(setDoc(ref, {friend_nights: false}));
  await assertSucceeds(setDoc(ref,
      {reactions: true, comments: false, replies: true, friend_nights: true}));
  await assertSucceeds(updateDoc(ref, {friend_nights: false}));
  await assertSucceeds(getDoc(ref));
  await assertFails(setDoc(ref, {reactions: "off"}));
  await assertFails(setDoc(ref, {replies: 0}));
  await assertFails(setDoc(ref, {friend_nights: "off"}));
  await assertFails(updateDoc(ref, {friend_nights: null}));
  await assertFails(setDoc(ref, {reactions: true, mentions: false}));
  await assertFails(updateDoc(ref, {extra: true}));
  await assertFails(setDoc(doc(alice, "notification_prefs/bob"),
      {reactions: false}));
  await assertSucceeds(deleteDoc(ref));

  await assertSucceeds(setDoc(ref, {comments: false}));
  for (const fs of [
    env.authenticatedContext("bob").firestore(),
    env.unauthenticatedContext().firestore(),
  ]) {
    await assertFails(getDoc(doc(fs, "notification_prefs/alice")));
    await assertFails(setDoc(doc(fs, "notification_prefs/alice"),
        {comments: true}));
    await assertFails(getDocs(collection(fs, "notification_prefs")));
  }
});

test("prefs rules: no prefs writes once account deletion has started", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"),
        {startedAt: 1});
  });
  const alice = env.authenticatedContext("alice").firestore();
  await assertFails(setDoc(doc(alice, "notification_prefs/alice"),
      {reactions: false}));
});

// completeLibraryPhoto against the real Firestore emulator. The bucket is an
// in-memory fake: there is no Storage emulator here.
const PHOTO_PLAN = "users/alice/night_recoveries/e1";
const photoBucket = () => ({
  name: "demo-bucket",
  saved: [],
  file(path) {
    return {save: async (buffer, options) => {
      this.saved.push({path, buffer, options});
    }};
  },
});
const seedPhotoItem = async () => {
  await db.doc("recovery_library/item1").set({
    name: "Open window", kind: "activity", photoStatus: "generating",
    review: "pending", photoUrl: null, pendingPlanPaths: [PHOTO_PLAN],
  });
};

test("library photo: the stored photo is filled into the waiting plan", async () => {
  await seedPhotoItem();
  await db.doc(PHOTO_PLAN).set({type: "morning", plan: {
    breakfast: {itemId: "b1", name: "Toast", photoUrl: null},
    activities: [
      {itemId: "item1", name: "Open window", photoUrl: null},
      {itemId: "a2", name: "Walk", photoUrl: null},
    ],
  }});
  const bucket = photoBucket();
  await completeLibraryPhoto({
    db, bucket, itemId: "item1", now: 5,
    generate: async () => Buffer.from([0xff, 0xd8, 0xff]),
  });
  assert.equal(bucket.saved[0].path, "recovery-library/item1.jpg");
  const item = (await db.doc("recovery_library/item1").get()).data();
  assert.equal(item.photoStatus, "ready");
  assert.match(
      item.photoUrl, /recovery-library%2Fitem1\.jpg\?alt=media&token=/);
  assert.deepEqual(item.pendingPlanPaths, []);
  const plan = (await db.doc(PHOTO_PLAN).get()).data().plan;
  assert.equal(plan.activities[0].photoUrl, item.photoUrl);
  assert.equal(plan.activities[1].photoUrl, null);
  assert.equal(plan.breakfast.photoUrl, null);
});

test("library photo: a failed generation marks the item failed", async () => {
  await seedPhotoItem();
  await db.doc(PHOTO_PLAN).set({type: "morning", plan: {
    breakfast: {itemId: "b1", name: "Toast", photoUrl: null},
    activities: [{itemId: "item1", name: "Open window", photoUrl: null}],
  }});
  await completeLibraryPhoto({
    db, bucket: photoBucket(), itemId: "item1", now: 5,
    generate: async () => {
      throw new Error("blocked");
    },
  });
  const item = (await db.doc("recovery_library/item1").get()).data();
  assert.equal(item.photoStatus, "failed");
  assert.deepEqual(item.pendingPlanPaths, []);
  const plan = (await db.doc(PHOTO_PLAN).get()).data().plan;
  assert.equal(plan.activities[0].photoUrl, null);
});

test("library photo: a deleted plan doc is not recreated", async () => {
  await seedPhotoItem();
  await completeLibraryPhoto({
    db, bucket: photoBucket(), itemId: "item1", now: 5,
    wait: async () => {},
    generate: async () => Buffer.from("x"),
  });
  assert.equal((await db.doc(PHOTO_PLAN).get()).exists, false);
  const item = (await db.doc("recovery_library/item1").get()).data();
  assert.equal(item.photoStatus, "ready");
  assert.deepEqual(item.pendingPlanPaths, []);
});

test("library photo: two photos for one plan both land", async () => {
  for (const id of ["item1", "item2"]) {
    await db.doc(`recovery_library/${id}`).set({
      name: id, kind: "activity", photoStatus: "generating",
      review: "pending", photoUrl: null, pendingPlanPaths: [PHOTO_PLAN],
    });
  }
  await db.doc(PHOTO_PLAN).set({type: "morning", plan: {
    breakfast: {itemId: "b1", name: "Toast", photoUrl: null},
    activities: [
      {itemId: "item1", name: "One", photoUrl: null},
      {itemId: "item2", name: "Two", photoUrl: null},
    ],
  }});
  await Promise.all(["item1", "item2"].map((itemId) => completeLibraryPhoto({
    db, bucket: photoBucket(), itemId, now: 5,
    generate: async () => Buffer.from("x"),
  })));
  const {activities} = (await db.doc(PHOTO_PLAN).get()).data().plan;
  assert.match(activities[0].photoUrl, /item1/);
  assert.match(activities[1].photoUrl, /item2/);
});

test("library photo: a path added during generation is filled, not erased", async () => {
  const late = "users/bob/night_recoveries/e9";
  await seedPhotoItem();
  const lateDoc = {type: "morning", plan: {
    breakfast: {itemId: "b1", name: "Toast", photoUrl: null},
    activities: [{itemId: "item1", name: "Open window", photoUrl: null}],
  }};
  await db.doc(late).set(lateDoc);
  await completeLibraryPhoto({
    db, bucket: photoBucket(), itemId: "item1", now: 5,
    generate: async () => {
      await db.doc("recovery_library/item1").update(
          {pendingPlanPaths: [PHOTO_PLAN, late]});
      return Buffer.from("x");
    },
  });
  const plan = (await db.doc(late).get()).data().plan;
  assert.ok(plan.activities[0].photoUrl);
  const item = (await db.doc("recovery_library/item1").get()).data();
  assert.deepEqual(item.pendingPlanPaths, []);
});

// --- Display names and friends-only profile stats ---------------------------
const STATS = {
  nights: 12, avg_drinks: 3.5, avg_water: 2, favorite_drink: "Beer",
  member_since: 1700000000000, updated_at: 1700000000001,
};

test("social: setDisplayName stores the name and an empty one removes it", async () => {
  await claim("a", "lorenzo");
  assert.deepEqual(
      await call("setDisplayName", "a", {name: "  Lorenzo O "}),
      {name: "Lorenzo O"},
  );
  assert.equal((await db.doc("public_profiles/a").get()).data().name, "Lorenzo O");
  assert.deepEqual(await call("setDisplayName", "a", {name: "   "}), {name: null});
  const after = (await db.doc("public_profiles/a").get()).data();
  assert.equal("name" in after, false);
  assert.equal(after.username, "lorenzo");
});

test("social: setDisplayName needs a profile and no pending deletion", async () => {
  await assert.rejects(
      call("setDisplayName", "ghost", {name: "Boo"}),
      (e) => e.code === "failed-precondition" &&
        e.message === "Pick a username first.",
  );
  await claim("a", "lorenzo");
  await db.doc("account_deletions/a").set({startedAt: 1});
  await assert.rejects(
      call("setDisplayName", "a", {name: "Boo"}),
      (e) => e.code === "failed-precondition",
  );
});

test("social: search and suggestions carry the display name", async () => {
  await claim("a", "lorenzo");
  await claim("b", "lola");
  await call("setDisplayName", "a", {name: "Lorenzo O"});
  assert.equal((await search("b", "lo")).results[0].name, "Lorenzo O");
  assert.equal((await search("a", "lo")).results[0].name, null);

  await claim("c", "carl");
  await claim("d", "dina");
  await db.doc("friendships/c/friends/b").set({since: 1});
  await db.doc("friendships/b/friends/c").set({since: 1});
  await db.doc("friendships/c/friends/d").set({since: 1});
  await db.doc("friendships/d/friends/c").set({since: 1});
  await call("setDisplayName", "d", {name: "Dina D"});
  const found = await call("suggestFriends", "b", {});
  assert.deepEqual(found.results.map((r) => [r.uid, r.name]), [["d", "Dina D"]]);
});

test("profile_stats: owner writes, friend reads, others cannot", async () => {
  const alice = env.authenticatedContext("alice").firestore();
  await assertSucceeds(setDoc(doc(alice, "profile_stats/alice"), STATS));
  await assertSucceeds(setDoc(doc(alice, "profile_stats/alice"), {
    nights: 0, avg_drinks: 0, avg_water: 0, member_since: 1, updated_at: 2,
  }));
  await assertSucceeds(setDoc(doc(alice, "profile_stats/alice"), STATS));
  await assertSucceeds(getDoc(doc(alice, "profile_stats/alice")));
  await seedFriendship("alice", "bob");
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, "profile_stats/alice")));
  const carol = env.authenticatedContext("carol").firestore();
  await assertFails(getDoc(doc(carol, "profile_stats/alice")));
  const anon = env.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(anon, "profile_stats/alice")));
  await assertFails(setDoc(doc(bob, "profile_stats/alice"), STATS));
  await assertSucceeds(deleteDoc(doc(alice, "profile_stats/alice")));
});

test("profile_stats: a friend loses access after unfriending", async () => {
  await seedFriendship("alice", "bob");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "profile_stats/alice"), STATS);
  });
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(bob, "profile_stats/alice")));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), "friendships/alice/friends/bob"));
  });
  await assertFails(getDoc(doc(bob, "profile_stats/alice")));
});

test("profile_stats: bad shapes are rejected", async () => {
  const ref = doc(env.authenticatedContext("alice").firestore(), "profile_stats/alice");
  await assertFails(setDoc(ref, {...STATS, extra: 1}));
  await assertFails(setDoc(ref, {...STATS, nights: -1}));
  await assertFails(setDoc(ref, {...STATS, nights: 100001}));
  await assertFails(setDoc(ref, {...STATS, nights: 1.5}));
  await assertFails(setDoc(ref, {...STATS, avg_drinks: 101}));
  await assertFails(setDoc(ref, {...STATS, avg_water: -0.1}));
  await assertFails(setDoc(ref, {...STATS, avg_drinks: NaN}));
  await assertFails(setDoc(ref, {...STATS, avg_water: Infinity}));
  await assertFails(setDoc(ref, {...STATS, favorite_drink: "x".repeat(41)}));
  // 20 flags are 40 code points but 80 UTF-16 code units: too long.
  await assertFails(setDoc(ref, {...STATS, favorite_drink: "🇲🇽".repeat(20)}));
  await assertFails(setDoc(ref, {...STATS, favorite_drink: 5}));
  await assertFails(setDoc(ref, {...STATS, member_since: 1.5}));
  await assertFails(setDoc(ref, {...STATS, updated_at: "now"}));
});

// The app cuts favorite_drink to fit this count (ProfileStats.truncated).
test("profile_stats: favorite_drink size counts UTF-16 code units", async () => {
  const ref = doc(env.authenticatedContext("alice").firestore(), "profile_stats/alice");
  // Accented and CJK letters are one unit each: 40 of them fit, 41 don't.
  await assertSucceeds(setDoc(ref, {...STATS, favorite_drink: "é".repeat(40)}));
  await assertSucceeds(setDoc(ref, {...STATS, favorite_drink: "日".repeat(40)}));
  await assertFails(setDoc(ref, {...STATS, favorite_drink: "日".repeat(41)}));
  // A flag is two code points, four units: 10 fit (40 units), 11 don't.
  await assertSucceeds(setDoc(ref, {...STATS, favorite_drink: "🇲🇽".repeat(10)}));
  await assertFails(setDoc(ref, {...STATS, favorite_drink: "🇲🇽".repeat(11)}));
  await assertFails(setDoc(ref, {...STATS, favorite_drink: "🇲🇽".repeat(20)}));
});

test("profile_stats: nothing is written while a deletion is pending", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"), {startedAt: 1});
  });
  const ref = doc(env.authenticatedContext("alice").firestore(), "profile_stats/alice");
  await assertFails(setDoc(ref, STATS));
});

// --- Pushes when a friend starts a night -----------------------------------
const nightStart = require("../night-start");
const NIGHT_AT = 1764000000000;
const B_TOKEN = "b0".repeat(32);
const C_TOKEN = "c0".repeat(32);
const nightPushes = async ({
  startedAt = NIGHT_AT, now = NIGHT_AT, result = {status: 200, reason: ""},
} = {}) => {
  const sent = [];
  await db.doc("shared_nights/A").set({started_at: startedAt,
    expires_at: AdminTimestamp.fromMillis(now + 24 * 3600000)});
  const outcome = await nightStart.notifyFriendsOfNight({
    db, uid: "A", startedAt, now,
    send: async (environment, token, payload) => {
      sent.push({environment, token, payload});
      return result;
    },
  });
  return {sent, outcome};
};
const tokenWith = (uid, token, features = ["threads", "nights"]) =>
  registerPushToken({db, uid,
    data: {token, environment: "production", features}});
// A's friends are B and C; D has the app but is not A's friend.
const nightCrew = async () => {
  for (const [uid, name] of [["A", "alpha"], ["B", "bravo"],
    ["C", "carla"], ["D", "diego"]]) {
    await claim(uid, name);
  }
  await befriend("A", "B");
  await befriend("A", "C");
  await tokenWith("B", B_TOKEN);
  await tokenWith("C", C_TOKEN);
  await tokenWith("D", "d0".repeat(32));
};

test("night start: each friend with the app gets one neutral push", async () => {
  await nightCrew();
  const {sent, outcome} = await nightPushes();
  assert.deepEqual(outcome, {sent: 2, skipped: null});
  assert.deepEqual(sent.map((push) => push.token).sort(), [B_TOKEN, C_TOKEN]);
  for (const push of sent) {
    assert.equal(push.environment, "production");
    assert.deepEqual(push.payload, {
      aps: {
        "alert": {body: "@alpha started a night"},
        "sound": "default",
        "thread-id": `A_${NIGHT_AT}`,
      },
      route: "thread",
      owner: "A",
      started_at: NIGHT_AT,
    });
  }
  assert.deepEqual((await db.doc("night_start_pushes/A").get()).data(),
      {started_at: NIGHT_AT, sent_at: NIGHT_AT});
});

test("night start: the switch, an older app or no token means no push", async () => {
  await nightCrew();
  await db.doc("notification_prefs/B").set({friend_nights: false});
  // An app from before the switch registered only "threads".
  await tokenWith("C", C_TOKEN, ["threads"]);
  assert.deepEqual(await nightPushes(),
      {sent: [], outcome: {sent: 0, skipped: null}});

  // Only friend_nights turns it off, and a friend with no token gets nothing.
  await db.doc("notification_prefs/B")
      .set({reactions: false, comments: false, replies: false});
  await db.doc("push_tokens/C").delete();
  const later = NIGHT_AT + nightStart.COOLDOWN_MS;
  const {sent} = await nightPushes({startedAt: later, now: later});
  assert.deepEqual(sent.map((push) => push.token), [B_TOKEN]);
});

test("night start: a dead token is removed", async () => {
  await nightCrew();
  const {outcome} = await nightPushes(
      {result: {status: 410, reason: "Unregistered"}});
  assert.deepEqual(outcome, {sent: 0, skipped: null});
  assert.equal(await exists("push_tokens/B"), false);
  assert.equal(await exists("push_tokens/C"), false);
  assert.equal(await exists("push_tokens/D"), true);
});

test("night start: one push per night, and none again for 12 hours", async () => {
  await nightCrew();
  assert.equal((await nightPushes()).sent.length, 2);
  // A retried trigger, or the same night shown again after incognito.
  assert.deepEqual(await nightPushes({now: NIGHT_AT + 60000}),
      {sent: [], outcome: {sent: 0, skipped: "duplicate"}});
  // Its start moved, or a second night begun, inside the cooldown.
  for (const at of [NIGHT_AT + 30 * 60000,
    NIGHT_AT + nightStart.COOLDOWN_MS - 1]) {
    assert.deepEqual(await nightPushes({startedAt: at, now: at}),
        {sent: [], outcome: {sent: 0, skipped: "cooldown"}});
  }
  const nextDay = NIGHT_AT + nightStart.COOLDOWN_MS;
  assert.equal((await nightPushes({startedAt: nextDay, now: nextDay}))
      .sent.length, 2);
});

test("night start: two deliveries of the same write send once", async () => {
  await nightCrew();
  const [one, two] = await Promise.all([nightPushes(), nightPushes()]);
  assert.equal(one.sent.length + two.sent.length, 2);
  assert.deepEqual([one.outcome.skipped, two.outcome.skipped].sort(),
      ["duplicate", null].sort());
});

test("night start: nothing without a profile, friends, or once deleting", async () => {
  assert.deepEqual(await nightPushes(),
      {sent: [], outcome: {sent: 0, skipped: "no-profile"}});
  await claim("A", "alpha");
  assert.deepEqual(await nightPushes(),
      {sent: [], outcome: {sent: 0, skipped: null}});

  await env.clearFirestore();
  await nightCrew();
  await db.doc("account_deletions/A").set({startedAt: 1});
  assert.deepEqual(await nightPushes(),
      {sent: [], outcome: {sent: 0, skipped: "deleting"}});
  assert.equal(await exists("night_start_pushes/A"), false);
});

// interactions: threads of one photo post
const P1 = "photoOne1";
const seedPostedPhoto = (photoId = P1, owner = "A") =>
  db.doc(`night_photos/${owner}/nights/${T}/photos/${photoId}`)
      .set({uid: owner, expires_at: inMs(3600 * 1000)});
const reactOnPhoto = (uid, emoji, photoId = P1, {notify = makeNotify().notify,
  now} = {}) => interactions.reactToNight({db, uid,
  data: {owner: "A", startedAt: T, photoId, emoji}, notify, now});
const photoThreadDoc = async (photoId = P1) =>
  (await db.doc(`night_threads/A_${T}_${photoId}`).get()).data();

test("photo threads: react, comment and read a friend's photo", async () => {
  await commentsSetup();
  await seedPostedPhoto();
  assert.deepEqual(await reactOnPhoto("B", "beer"), {emoji: "beer"});
  const said = await interactions.addComment({db, uid: "C",
    data: {owner: "A", startedAt: T, photoId: P1, text: "nice one"},
    notify: makeNotify().notify, now: 1000000});

  const doc = await photoThreadDoc();
  assert.equal(doc.owner, "A");
  assert.equal(doc.started_at, T);
  assert.equal(doc.photo_id, P1);
  assert.equal(doc.reactions.beer, 1);
  assert.equal(doc.comment_count, 1);

  const read = await interactions.getNightThread({db, uid: "B",
    data: {owner: "A", startedAt: T, photoId: P1}});
  assert.deepEqual(read.reactions.map((r) => [r.uid, r.emoji]),
      [["B", "beer"]]);
  assert.deepEqual(read.comments.map((c) => [c.id, c.text]),
      [[said.id, "nice one"]]);

  // The night's own thread is untouched, and reads empty.
  assert.equal(await exists(`night_threads/A_${T}`), false);
  const night = await interactions.getNightThread({db, uid: "B",
    data: {owner: "A", startedAt: T}});
  assert.deepEqual(night, {reactions: [], comments: []});

  await interactions.deleteComment({db, uid: "C",
    data: {owner: "A", startedAt: T, photoId: P1, commentId: said.id}});
  assert.equal((await photoThreadDoc()).comment_count, 0);
  assert.equal(await exists(`night_threads/A_${T}_${P1}/comments/${said.id}`),
      false);
});

test("photo threads: a deleted photo can't be reacted to or commented on", async () => {
  await commentsSetup();
  const gone = (e) => e.code === "not-found" &&
    e.message === "This photo is no longer available.";
  await assert.rejects(reactOnPhoto("B", "beer"), gone);
  await assert.rejects(interactions.addComment({db, uid: "B",
    data: {owner: "A", startedAt: T, photoId: P1, text: "hi"},
    notify: makeNotify().notify}), gone);
  await assert.rejects(interactions.getNightThread({db, uid: "B",
    data: {owner: "A", startedAt: T, photoId: P1}}), gone);
  await assert.rejects(interactions.deleteComment({db, uid: "B",
    data: {owner: "A", startedAt: T, photoId: P1, commentId: "c1"}}), gone);
  assert.equal(await exists(`night_threads/A_${T}_${P1}`), false);
  // A stranger still hits the night's own check first.
  await claim("X", "xavier");
  await assert.rejects(reactOnPhoto("X", "beer"),
      (e) => e.code === "permission-denied");
});

test("photo threads: an invalid photoId is rejected", async () => {
  await commentsSetup();
  for (const photoId of ["p_1", "", 42, "a/b"]) {
    await assert.rejects(reactOnPhoto("B", "beer", photoId),
        (e) => e.code === "invalid-argument");
    await assert.rejects(interactions.addComment({db, uid: "B",
      data: {owner: "A", startedAt: T, photoId, text: "hi"},
      notify: makeNotify().notify}),
    (e) => e.code === "invalid-argument");
    await assert.rejects(interactions.getNightThread({db, uid: "B",
      data: {owner: "A", startedAt: T, photoId}}),
    (e) => e.code === "invalid-argument");
  }
});

test("photo thread pushes use photo copy and need the photos feature", async () => {
  await commentsSetup();
  await seedPostedPhoto();
  const withFeatures = (features) => registerPushToken({db, uid: "A",
    data: {token: PUSH_TOKEN, environment: "production", features}});

  // A token with only "threads" gets no photo push.
  await withFeatures(["threads"]);
  let pushes = threadPushes();
  await reactOnPhoto("B", "beer", P1, {notify: pushes.notify, now: 0});
  assert.deepEqual(pushes.sent, []);

  // The same token still gets night pushes.
  pushes = threadPushes();
  await interactions.reactToNight({db, uid: "B", notify: pushes.notify,
    now: 0, data: {owner: "A", startedAt: T, emoji: "beer"}});
  assert.equal(pushes.sent.length, 1);
  assert.equal(pushes.sent[0].payload.aps.alert.body,
      "@bobby reacted 🍻 to your night");
  assert.equal(pushes.sent[0].payload.aps["thread-id"], `A_${T}`);
  assert.equal("photo_id" in pushes.sent[0].payload, false);

  // With "photos" the photo push arrives, with photo copy and keys.
  await withFeatures(["threads", "photos"]);
  pushes = threadPushes();
  await reactOnPhoto("C", "beer", P1, {notify: pushes.notify,
    now: 16 * 60 * 1000});
  assert.equal(pushes.sent.length, 1);
  assert.deepEqual(pushes.sent[0].payload, {
    aps: {
      "alert": {body: "@carla reacted 🍻 to your photo"},
      "sound": "default",
      "thread-id": `A_${T}_${P1}`,
    },
    route: "thread",
    owner: "A",
    started_at: T,
    photo_id: P1,
  });
});

test("photo thread copy for each kind", async () => {
  await registerPushToken({db, uid: "A", data: {token: PUSH_TOKEN,
    environment: "production", features: ["photos"]}});
  const {sent, notify} = threadPushes();
  const onPhoto = {...ON_OLIVES, photoId: P1};
  await notify("A", "reaction", {...onPhoto, emoji: "🍻", others: 1});
  await notify("A", "reaction", {...onPhoto, emoji: "🍻", others: 4});
  await notify("A", "comment", {...onPhoto, text: "nice one"});
  await notify("A", "reply", {...onPhoto, text: "same"});
  await notify("A", "reply", {...onPhoto, from: "olive", text: "thanks"});
  await notify("A", "mention", {...onPhoto, text: "@alice look"});
  assert.deepEqual(sent.map((s) => s.payload.aps.alert.body), [
    "@bobby and 1 other reacted to your photo",
    "@bobby and 4 others reacted to your photo",
    "@bobby commented on your photo: nice one",
    "@bobby on @olive's photo: same",
    "@olive replied on their photo: thanks",
    "@bobby mentioned you on @olive's photo: @alice look",
  ]);
});

test("photo threads: comment limits and reaction pushes count per night", async () => {
  await commentsSetup();
  const P2 = "photoTwo2";
  await seedPostedPhoto(P1);
  await seedPostedPhoto(P2);
  const say = (uid, text, now, photoId) => interactions.addComment({db, uid,
    data: {owner: "A", startedAt: T, text, ...(photoId ? {photoId} : {})},
    notify: makeNotify().notify, now});
  const slow = (e) => e.code === "resource-exhausted" &&
    e.message === "Slow down a little.";

  // One limit doc per person on the night, never on a photo's thread.
  await say("B", "one", 1000000, P1);
  const limit = (await db.doc(`night_threads/A_${T}/limits/B`).get()).data();
  assert.equal(limit.count, 1);
  assert.equal(await exists(`night_threads/A_${T}_${P1}/limits/B`), false);
  assert.equal(await exists(`night_threads/A_${T}`), false);
  // The gap holds across the night's photos and its own thread.
  await assert.rejects(say("B", "two", 1001000, P2), slow);
  await assert.rejects(say("B", "two", 1001000), slow);
  await say("B", "two", 1003000, P2);
  await say("B", "three", 1006000);
  assert.equal(
      (await db.doc(`night_threads/A_${T}/limits/B`).get()).data().count, 3);
  await db.doc(`night_threads/A_${T}/limits/B`).update({count: 50});
  await assert.rejects(say("B", "again", 2000000, P1),
      (e) => e.code === "resource-exhausted" &&
        e.message === "That's the comment limit for this night.");

  // One reaction push per reactor per night across photos.
  const reacted = async (uid, photoId, now) => {
    const pushes = makeNotify();
    await reactOnPhoto(uid, "beer", photoId, {notify: pushes.notify, now});
    return pushes.calls.length;
  };
  const minute = 60 * 1000;
  assert.equal(await reacted("B", P1, 0), 1);
  assert.equal(await reacted("B", P2, minute), 0);
  assert.equal(await reacted("C", P2, 2 * minute), 0);
  assert.equal(await reacted("C", P1, 16 * minute), 1);
  const gate = (await db.doc(
      `night_threads/A_${T}/limits/photo_reactions`).get()).data();
  assert.deepEqual(gate.pushed_reactors, ["B", "C"]);
  assert.equal(gate.last_reaction_push_at, 16 * minute);
  // The night's own thread keeps its own gate.
  const night = makeNotify();
  await react("B", "beer", {notify: night.notify, now: 17 * minute});
  assert.equal(night.calls.length, 1);
});

// --- The backend ends idle nights -------------------------------------------
const nightEnd = require("../night-end");

test("endIdleNights ends an idle night everywhere the app would, and " +
    "leaves a live one", async () => {
  const HOUR = 3600000;
  const now = Date.now();
  // Whole second on the shared night; the night itself kept a fraction.
  const started = Math.floor((now - 10 * HOUR) / 1000) * 1000;
  const lastDrink = now - 8 * HOUR;
  await db.doc("users/A/night_events/n1").set({
    started_at: started + 250.5, driving_mode: false, created_at: started,
  });
  await db.doc("users/A/drink_entries/d1").set({
    ...ENTRY, event_id: "n1", timestamp_ms: lastDrink,
  });
  await db.doc("shared_nights/A").set({
    started_at: started,
    last_drink_at: lastDrink,
    expires_at: AdminTimestamp.fromMillis(lastDrink + 24 * HOUR),
    samples: [{t: started, b: 0.02}],
    drinks: [{name: "Beer"}],
  });
  await db.doc("live_activities/A").set({
    token: "ab".repeat(32), template: {eventId: "n1"}, samples: [],
    expiresAt: started,
  });
  // B logged a drink an hour ago: B's night goes on.
  await db.doc("users/B/night_events/m1").set({
    started_at: started, driving_mode: false, created_at: started,
  });
  await db.doc("users/B/drink_entries/d1").set({
    ...ENTRY, event_id: "m1", timestamp_ms: now - HOUR,
  });

  const result = await nightEnd.endIdleNights({db, now});
  assert.deepEqual(result, {checked: 2, ended: 1});

  const end = lastDrink + HOUR;
  const n1 = (await db.doc("users/A/night_events/n1").get()).data();
  assert.equal(n1.ended_at, end);
  assert.equal(n1.ended_by, "idle");
  const shared = (await db.doc("shared_nights/A").get()).data();
  assert.equal(shared.ended_at, end);
  assert.equal(shared.expires_at.toMillis(), end + 24 * HOUR);
  assert.equal(shared.last_drink_at, lastDrink);
  const copy = (await db.doc(`shared_nights/A/ended/${started}`).get()).data();
  assert.deepEqual(copy, shared);
  assert.equal((await db.doc("live_activities/A").get()).data().endedAt, end);
  const m1 = (await db.doc("users/B/night_events/m1").get()).data();
  assert.equal(m1.ended_at, undefined);

  // The ended night reads as ended to the app's own rules: its next push
  // still lands.
  const client = env.authenticatedContext("A").firestore();
  await assertSucceeds(setDoc(doc(client, "users/A/night_events/n1"), {
    started_at: started + 250.5, driving_mode: false, created_at: started,
    ended_at: end,
  }, {merge: true}));

  // A second run finds nothing more to do.
  assert.deepEqual(await nightEnd.endIdleNights({db, now: now + HOUR}),
      {checked: 2, ended: 0});
});

// --- The activity bell: activity/{uid} and its rows -------------------------
// The callables that store each event write the rows. Here they run on the
// emulator's Firestore: its real merges, transactions, collection-group
// queries, count() and rules.
const activityRows = require("../activity");
const {activityBadge, ROW_TTL_MS} = activityRows;
// The ids of the rows in someone's bell, sorted.
const bellRows = async (uid) =>
  (await db.collection(`activity/${uid}/items`).get()).docs
      .map((row) => row.id).sort();
const commentOnPhoto = (uid, text, now, photoId = P1) =>
  interactions.addComment({db, uid,
    data: {owner: "A", startedAt: T, photoId, text},
    notify: makeNotify().notify, now});

test("activity rules: only the owner reads, seen_at is the server's time, rows only get opened", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const fs = ctx.firestore();
    await setDoc(doc(fs, "activity/alice"), {seen_at: Timestamp.fromMillis(1)});
    await setDoc(doc(fs, "activity/alice/items/c_1"),
        {kind: "comment", opened: false, at: 1});
  });
  const bell = "activity/alice";
  const row = `${bell}/items/c_1`;
  // ActivityStore's listener: order(by: "at", descending: true), limit 100.
  const appQuery = (fs) => query(collection(fs, `${bell}/items`),
      orderBy("at", "desc"), limit(100));
  const alice = env.authenticatedContext("alice").firestore();
  const bob = env.authenticatedContext("bob").firestore();
  await assertSucceeds(getDoc(doc(alice, bell)));
  const listed = await assertSucceeds(getDocs(appQuery(alice)));
  assert.deepEqual(listed.docs.map((d) => d.id), ["c_1"]);
  for (const fs of [bob, env.unauthenticatedContext().firestore()]) {
    await assertFails(getDoc(doc(fs, bell)));
    await assertFails(getDocs(appQuery(fs)));
    await assertFails(getDoc(doc(fs, row)));
  }
  // A bell is got by its id, never listed.
  await assertFails(getDocs(collection(alice, "activity")));

  // seen_at is the only key, and only ever the server's time.
  await assertSucceeds(setDoc(doc(alice, bell), {seen_at: serverTimestamp()}));
  await assertFails(setDoc(doc(alice, bell),
      {seen_at: Timestamp.fromMillis(1)}));
  await assertFails(setDoc(doc(alice, bell),
      {seen_at: serverTimestamp(), extra: 1}));
  await assertFails(setDoc(doc(bob, bell), {seen_at: serverTimestamp()}));
  // The first time someone opens the bell, the write creates the doc.
  const carol = env.authenticatedContext("carol").firestore();
  await assertSucceeds(setDoc(doc(carol, "activity/carol"),
      {seen_at: serverTimestamp()}));

  // A row only ever gets opened, and only by its owner.
  await assertFails(updateDoc(doc(bob, row), {opened: true}));
  await assertFails(updateDoc(doc(alice, row), {opened: true, text: "x"}));
  await assertSucceeds(updateDoc(doc(alice, row), {opened: true}));
  await assertFails(updateDoc(doc(alice, row), {opened: false}));

  // Only the server creates or deletes a row; no client deletes a bell.
  await assertFails(setDoc(doc(alice, `${bell}/items/c_2`),
      {kind: "comment", opened: true, at: 2}));
  await assertFails(deleteDoc(doc(alice, row)));
  await assertFails(deleteDoc(doc(alice, bell)));

  // Nothing at all once the account's deletion has started.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "account_deletions/alice"), {a: 1});
  });
  await assertFails(getDoc(doc(alice, bell)));
  await assertFails(setDoc(doc(alice, bell), {seen_at: serverTimestamp()}));
  await assertFails(updateDoc(doc(alice, row), {opened: true}));
});

test("activity: comments and reactions on a photo fill the owner's bell, and deleting them empties it", async () => {
  await commentsSetup();
  await seedPostedPhoto(P1, "A");
  const photoThread = `A_${T}_${P1}`;
  const photo = {
    thread: photoThread, owner: "A", owner_name: "alice", started_at: T,
    photo_id: P1, thumb_url: null, preview: null,
  };
  // A stored row, with its TTL checked apart: the photo's thread's.
  const threadEnd = graceAfter((await db.doc("shared_nights/A").get()).data());
  const stored = async (path) => {
    const {expires_at: expiresAt, ...row} = (await db.doc(path).get()).data();
    assert.equal(expiresAt.toMillis(), threadEnd);
    return row;
  };

  const said = await commentOnPhoto("C", "nice one", 1000000);
  const commentRow = `activity/A/items/c_${said.id}`;
  assert.deepEqual(await stored(commentRow), {
    kind: "comment", at: 1000000, opened: false, from: "C",
    from_name: "carla", comment_id: said.id, text: "nice one", ...photo,
  });
  await reactOnPhoto("B", "beer", P1, {now: 2000000});
  const reactionRow = `activity/A/items/r_${photoThread}`;
  assert.deepEqual(await stored(reactionRow), {
    kind: "reaction", at: 2000000, opened: false, ...photo,
    reactors: [{uid: "B", username: "bobby", emoji: "beer"}],
    count: 1, emojis: {beer: 1},
  });
  // Neither the author nor the reactor gets a row.
  assert.deepEqual(await bellRows("B"), []);
  assert.deepEqual(await bellRows("C"), []);

  // The badge's two count() queries: unopened rows and friend requests,
  // each newer than seen_at. With no bell doc yet, all of them count.
  await db.doc("friend_requests/D_A")
      .set({from: "D", to: "A", created_at: 1500000});
  const badge = () => activityBadge({db, uid: "A"});
  const seenAt = (ms) =>
    db.doc("activity/A").set({seen_at: AdminTimestamp.fromMillis(ms)});
  assert.equal(await badge(), 3);
  // A row at exactly seen_at counts as seen.
  await seenAt(1000000);
  assert.equal(await badge(), 2);
  await seenAt(1500000);
  assert.equal(await badge(), 1);
  await db.doc(reactionRow).update({opened: true});
  assert.equal(await badge(), 0);

  // Deleting the comment and taking the reaction back empty every bell.
  await interactions.deleteComment({db, uid: "C",
    data: {owner: "A", startedAt: T, photoId: P1, commentId: said.id}});
  assert.equal(await exists(commentRow), false);
  await reactOnPhoto("B", null, P1, {now: 3000000});
  assert.equal(await exists(reactionRow), false);
  assert.equal((await db.collectionGroup("items").get()).size, 0);
});

test("activity: an expired night's rows stay a month without what was shared, and go with an account", async () => {
  await commentsSetup();
  await seedPostedPhoto(P1, "A");
  const said = await commentOnPhoto("C", "nice one", 1000000);
  await reactOnPhoto("B", "beer", P1, {now: 2000000});
  const thread = `A_${T}_${P1}`;
  await activityRows.retireItemsOfThread({db, thread});
  const row = async (id) => (await db.doc(`activity/A/items/${id}`).get()).data();
  const comment = await row(`c_${said.id}`);
  assert.equal(comment.text, null);
  assert.equal(comment.from_name, "carla");
  assert.equal(comment.expires_at.toMillis(), 1000000 + ROW_TTL_MS);
  const reaction = await row(`r_${thread}`);
  assert.deepEqual(reaction.emojis, {});
  assert.deepEqual(reaction.reactors, [{uid: "B", username: "bobby"}]);
  assert.deepEqual(reaction.people, ["A", "B"]);
  // B's account goes: the collection-group query on people finds the row.
  await activityRows.deleteActivityOf({db, uid: "B"});
  assert.deepEqual(await bellRows("A"), [`c_${said.id}`]);
});

test("activity: taking back the only water leaves the row with no water key", async () => {
  await commentsSetup();
  await seedPostedPhoto(P1, "A");
  const row = db.doc(`activity/A/items/r_A_${T}_${P1}`);
  await reactOnPhoto("B", "beer", P1, {now: 1000000});
  await reactOnPhoto("C", "water", P1, {now: 2000000});
  assert.deepEqual((await row.get()).data().emojis, {beer: 1, water: 1});
  // A opens it. Taking a reaction back renames the row without reopening
  // it, and replaces emojis whole: a merge would keep the water key.
  await row.update({opened: true});
  await reactOnPhoto("C", null, P1, {now: 3000000});
  const after = (await row.get()).data();
  assert.deepEqual(after.emojis, {beer: 1});
  assert.deepEqual(after.reactors,
      [{uid: "B", username: "bobby", emoji: "beer"}]);
  assert.equal(after.count, 1);
  assert.equal(after.opened, true);
  assert.equal(after.at, 2000000);
});

test("activity: accepting writes an accepted row; unfriending removes it", async () => {
  await twoUsers();
  await claim("C", "carla");
  const {calls, notify} = makeNotify();
  await call("sendFriendRequest", "A", {toUid: "B"}, notify);
  await call("respondToFriendRequest", "B", {fromUid: "A", accept: true}, notify);
  // B accepted A's request: the row is in A's bell, for thirty days.
  const {at, expires_at: expiresAt, ...accepted} =
    (await db.doc("activity/A/items/a_B").get()).data();
  assert.deepEqual(accepted,
      {kind: "accepted", opened: false, from: "B", from_name: "bobby"});
  assert.equal(typeof at, "number");
  assert.equal(expiresAt.toMillis(), at + ROW_TTL_MS);
  // Sending a request to someone who already sent one accepts it too.
  await call("sendFriendRequest", "C", {toUid: "A"}, notify);
  await call("sendFriendRequest", "A", {toUid: "C"}, notify);
  assert.equal((await db.doc("activity/C/items/a_A").get()).data().from_name,
      "alice");
  assert.deepEqual(await bellRows("A"), ["a_B", "f_C"]);
  assert.deepEqual(await bellRows("B"), ["f_A"]);
  assert.deepEqual(calls, [
    ["B", "request", "alice"], ["A", "accepted", "bobby", "B"],
    ["A", "request", "carla"], ["C", "accepted", "alice", "A"],
  ]);

  // Unfriending takes the rows between those two, and only theirs.
  await call("removeFriend", "A", {friendUid: "B"}, notify);
  assert.deepEqual(await bellRows("A"), ["f_C"]);
  assert.deepEqual(await bellRows("B"), []);
  assert.deepEqual(await bellRows("C"), ["a_A"]);
  await call("removeFriend", "C", {friendUid: "A"}, notify);
  assert.deepEqual(await bellRows("C"), []);
});

test("activity: blocking removes rows both ways", async () => {
  await commentsSetup();
  await seedPostedPhoto(P1, "A");
  const fromB = await commentOnPhoto("B", "from bobby", 1000000);
  const fromC = await commentOnPhoto("C", "from carla", 1005000);
  const fromA = await commentOnPhoto("A", "from alice", 1010000);
  await reactOnPhoto("B", "beer", P1, {now: 1015000});
  await reactOnPhoto("C", "water", P1, {now: 1020000});
  const reactions = `r_A_${T}_${P1}`;
  // A has B's and C's comments and the reactions; B has replies from C and
  // A; C has A's reply.
  assert.deepEqual(await bellRows("A"),
      [`c_${fromB.id}`, `c_${fromC.id}`, reactions].sort());
  assert.deepEqual(await bellRows("B"),
      [`c_${fromA.id}`, `c_${fromC.id}`].sort());
  assert.deepEqual(await bellRows("C"), [`c_${fromA.id}`]);

  await call("blockUser", "A", {targetUid: "B"}, makeNotify().notify);
  // A keeps nothing from B, and the reactions row no longer names B.
  assert.deepEqual(await bellRows("A"), [`c_${fromC.id}`, reactions].sort());
  const row = (await db.doc(`activity/A/items/${reactions}`).get()).data();
  assert.deepEqual(row.reactors,
      [{uid: "C", username: "carla", emoji: "water"}]);
  assert.equal(row.count, 1);
  assert.deepEqual(row.emojis, {water: 1});
  // B keeps nothing from A, nor anything about A's photo.
  assert.deepEqual(await bellRows("B"), []);
  // Nobody else's bell changes.
  assert.deepEqual(await bellRows("C"), [`c_${fromA.id}`]);
});

test("activity: an owner deleting a post takes its rows from every inbox", async () => {
  await commentsSetup();
  const P2 = "photoTwo2";
  await seedPostedPhoto(P1, "A");
  await seedPostedPhoto(P2, "A");
  const one = await commentOnPhoto("B", "on one", 1000000);
  const also = await commentOnPhoto("C", "also on one", 1005000);
  const thanks = await commentOnPhoto("A", "thanks", 1010000);
  await reactOnPhoto("B", "beer", P1, {now: 1015000});
  const two = await commentOnPhoto("B", "on two", 1020000, P2);
  await reactOnPhoto("C", "water", P2, {now: 1025000});
  const rowsOf = async (photoId) => (await db.collectionGroup("items")
      .where("thread", "==", `A_${T}_${photoId}`).get())
      .docs.map((row) => row.ref.path).sort();
  assert.deepEqual(await rowsOf(P1), [
    `activity/A/items/c_${one.id}`, `activity/A/items/c_${also.id}`,
    `activity/A/items/r_A_${T}_${P1}`,
    `activity/B/items/c_${also.id}`, `activity/B/items/c_${thanks.id}`,
    `activity/C/items/c_${thanks.id}`,
  ].sort());
  const otherPhoto = [
    `activity/A/items/c_${two.id}`, `activity/A/items/r_A_${T}_${P2}`,
  ].sort();
  assert.deepEqual(await rowsOf(P2), otherPhoto);

  await nightPhotos.deleteNightPhoto({db, uid: "A",
    bucket: {file: () => ({delete: async () => {}})},
    data: {startedAt: T, photoId: P1}});
  assert.deepEqual(await rowsOf(P1), []);
  assert.deepEqual(await rowsOf(P2), otherPhoto);
});

// The owner's switches (docs/remote-switches.md), read the way index.js reads
// them. No app may read or write the document: flipping one from a phone
// would let anyone turn the app's features on and off.
const {
  makeSwitches, readSwitches, SWITCH_OF, SWITCHES_PATH,
} = require("../switches");
test("the switches document fills itself in and only the console changes it",
    async () => {
      // This is about the document, not about a slow read: wait for it.
      const waits = {first: 60000, later: 60000, limit: 60000};
      const isOff = (callable) => makeSwitches({
        read: () => readSwitches(db), waits,
      }).isOff(callable);
      const stored = async () => (await db.doc(SWITCHES_PATH).get()).data();

      // Production's starting state: no document, and no app can make one.
      const visitor = env.unauthenticatedContext().firestore();
      const member = env.authenticatedContext("alice").firestore();
      for (const client of [visitor, member]) {
        await assertFails(
            setDoc(doc(client, SWITCHES_PATH), {photo_posting: false}));
        await assertFails(getDoc(doc(client, SWITCHES_PATH)));
      }

      // The first read writes every switch as on, so the owner changes a
      // value that is already there.
      assert.equal(await isOff("postNightPhoto"), false);
      const everyField = [...new Set(Object.values(SWITCH_OF))].sort();
      assert.deepEqual(Object.keys(await stored()).sort(), everyField);
      assert.ok(Object.values(await stored()).every((value) => value === true));

      await db.doc(SWITCHES_PATH).update({photo_posting: false});
      assert.equal(await isOff("postNightPhoto"), true);
      assert.equal(await isOff("requestReport"), false);

      // A switch added later is filled in around what the owner has set.
      await db.doc(SWITCHES_PATH)
          .set({photo_posting: false, ai_reports: "false", note: "by hand"});
      assert.equal(await isOff("postNightPhoto"), true);
      assert.equal(await isOff("requestReport"), false, "only a boolean");
      const after = await stored();
      assert.equal(after.photo_posting, false);
      assert.equal(after.ai_reports, "false");
      assert.equal(after.note, "by hand");
      assert.equal(after.drink_lookup, true);

      for (const client of [visitor, member]) {
        await assertFails(getDoc(doc(client, SWITCHES_PATH)));
        await assertFails(
            setDoc(doc(client, SWITCHES_PATH), {photo_posting: true}));
        await assertFails(
            updateDoc(doc(client, SWITCHES_PATH), {photo_posting: true}));
        await assertFails(deleteDoc(doc(client, SWITCHES_PATH)));
      }
    });
