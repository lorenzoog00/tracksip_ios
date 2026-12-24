const {test} = require("node:test");
const assert = require("node:assert/strict");
const {readFileSync} = require("node:fs");
const {HttpsError} = require("firebase-functions/v2/https");
const {
  makeSwitches,
  readSwitches,
  pausedMessage,
  SWITCH_OF,
  REFRESH_MS,
  PAUSED,
} = require("./switches");

// A console that answers `fields` (a promise is a read still on its way),
// counting how often it is asked. `clock.ms` is the time the switches see;
// `waits` are real milliseconds, for the tests about a slow read.
const consoleWith = (fields, waits) => {
  const state = {fields, reads: 0, clock: {ms: 0}, errors: [], warnings: []};
  state.switches = makeSwitches({
    read: async () => {
      state.reads += 1;
      if (state.fields instanceof Error) throw state.fields;
      return state.fields;
    },
    now: () => state.clock.ms,
    log: {
      error: (...args) => state.errors.push(args),
      warn: (line) => state.warnings.push(line),
    },
    waits,
  });
  return state;
};

test("with no document everything is on", async () => {
  const state = consoleWith(undefined);
  for (const callable of Object.keys(SWITCH_OF)) {
    assert.equal(await state.switches.isOff(callable), false, callable);
  }
  assert.deepEqual(state.warnings, [], "nothing to say while all is on");
});

test("a field set to false turns its callables off, and only those", async () => {
  const {switches} = consoleWith({comments_and_reactions: false});
  assert.equal(await switches.isOff("addComment"), true);
  assert.equal(await switches.isOff("reactToNight"), true);
  assert.equal(await switches.isOff("postNightPhoto"), false);
  assert.equal(await switches.isOff("requestReport"), false);
});

// A typo in the console must never take a feature down: only the boolean
// false does, not the text "false", a zero or an empty field.
test("only the boolean false turns a switch off", async () => {
  for (const value of [true, "false", "off", 0, null, "", [], {}]) {
    const {switches} = consoleWith({photo_posting: value});
    assert.equal(
        await switches.isOff("postNightPhoto"), false, JSON.stringify(value));
  }
});

test("a change in the console is live within half a minute", async () => {
  const state = consoleWith({});
  assert.equal(await state.switches.isOff("lookupDrink"), false);

  state.fields = {drink_lookup: false};
  state.clock.ms = REFRESH_MS - 1;
  assert.equal(await state.switches.isOff("lookupDrink"), false);
  assert.equal(state.reads, 1, "the copy is trusted until it is 30 s old");

  state.clock.ms = REFRESH_MS;
  assert.equal(await state.switches.isOff("lookupDrink"), true);
  assert.equal(state.reads, 2);

  state.fields = {drink_lookup: true};
  state.clock.ms = 2 * REFRESH_MS;
  assert.equal(await state.switches.isOff("lookupDrink"), false);
});

test("calls that arrive together share one read", async () => {
  const state = consoleWith({ai_reports: false});
  const answers = await Promise.all([
    state.switches.isOff("requestReport"),
    state.switches.isOff("requestReport"),
    state.switches.isOff("postNightPhoto"),
  ]);
  assert.deepEqual(answers, [true, true, false]);
  assert.equal(state.reads, 1);
});

test("a read that fails leaves everything on and says so", async () => {
  const state = consoleWith(new Error("firestore is down"));
  assert.equal(await state.switches.isOff("requestReport"), false);
  assert.equal(state.errors.length, 1);
});

// Otherwise a Firestore hiccup would turn a paused feature back on, or add a
// failed read to every single call.
test("a read that fails keeps the last copy until the next try", async () => {
  const state = consoleWith({ai_reports: false});
  assert.equal(await state.switches.isOff("requestReport"), true);

  state.fields = new Error("firestore is down");
  state.clock.ms = REFRESH_MS;
  assert.equal(await state.switches.isOff("requestReport"), true);
  assert.equal(await state.switches.isOff("requestReport"), true);
  assert.equal(state.reads, 2, "the failed read is not repeated per call");

  state.fields = {};
  state.clock.ms = 2 * REFRESH_MS;
  assert.equal(await state.switches.isOff("requestReport"), false);
});

// Firestore's own deadline for a read is minutes. Without a limit here, one
// stuck read would hold every photo, comment and report with nothing paused.
test("a read that does not come back holds no call", async () => {
  let land;
  const slow = new Promise((resolve) => {
    land = resolve;
  });
  const state = consoleWith(slow, {first: 5, later: 5, limit: 1000});

  assert.equal(await state.switches.isOff("postNightPhoto"), false);
  assert.equal(await state.switches.isOff("addComment"), false);
  assert.equal(state.reads, 1, "the next call neither waits nor reads again");
  assert.equal(state.warnings.length, 1, "and it is said, once");
  assert.match(state.warnings[0], /no copy yet/);

  // It still counts when it lands, without waiting for the next interval.
  land({photo_posting: false});
  await slow;
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(await state.switches.isOff("postNightPhoto"), true);
  assert.equal(state.reads, 1);
});

test("a stuck read is given up and never turns a paused callable back on",
    async () => {
      const state = consoleWith(
          {photo_posting: false}, {first: 5, later: 5, limit: 20});
      assert.equal(await state.switches.isOff("postNightPhoto"), true);

      state.fields = new Promise(() => {});
      state.clock.ms = REFRESH_MS;
      assert.equal(await state.switches.isOff("postNightPhoto"), true);
      assert.match(state.warnings.at(-1), /going on with the last copy/);

      await new Promise((resolve) => setTimeout(resolve, 60));
      assert.equal(state.errors.length, 1, "given up at its limit");
      assert.equal(await state.switches.isOff("postNightPhoto"), true);
      assert.equal(state.reads, 2, "and not asked again within the interval");

      state.fields = {photo_posting: true};
      state.clock.ms = 2 * REFRESH_MS;
      assert.equal(await state.switches.isOff("postNightPhoto"), false);
      assert.equal(state.reads, 3);
    });

test("a read that fails after its wait is over is still handled", async () => {
  let fail;
  const failing = new Promise((_, reject) => {
    fail = reject;
  });
  const state = consoleWith(failing, {first: 5, later: 5, limit: 1000});
  assert.equal(await state.switches.isOff("postNightPhoto"), false);

  fail(new Error("firestore is down"));
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(state.errors.length, 1);
  assert.equal(await state.switches.isOff("postNightPhoto"), false);
  assert.equal(state.reads, 1);
});

// The trace the owner's change left: what is off, and what in the document
// turns nothing off because its name or its value is not a switch's.
test("what is off, and what is ignored, is said once per change", async () => {
  const state = consoleWith({photo_posting: false, photo_postings: false});
  await state.switches.isOff("postNightPhoto");
  assert.deepEqual(state.warnings, [
    "switches: off = [photo_posting], ignored = [photo_postings]",
  ]);

  state.clock.ms = REFRESH_MS;
  await state.switches.isOff("postNightPhoto");
  assert.equal(state.warnings.length, 1, "the same state is not said twice");

  state.fields = {photo_posting: true, ai_reports: "false"};
  state.clock.ms = 2 * REFRESH_MS;
  await state.switches.isOff("postNightPhoto");
  assert.equal(
      state.warnings[1], "switches: off = [], ignored = [ai_reports]");

  state.fields = {photo_posting: true};
  state.clock.ms = 3 * REFRESH_MS;
  await state.switches.isOff("postNightPhoto");
  assert.equal(state.warnings[2], "switches: off = [], ignored = []");
  assert.deepEqual(state.errors, [], "none of it is an error");
});

test("a paused callable refuses without running", async () => {
  const state = consoleWith({photo_posting: false});
  let ran = false;
  const handler = state.switches.pausable("postNightPhoto", async () => {
    ran = true;
  });
  await assert.rejects(handler({}), (error) => {
    // Anything but an HttpsError reaches the app as INTERNAL, with no message.
    assert.ok(error instanceof HttpsError);
    // A code the app's photo queue waits on and every screen lets retry, and
    // an HTTP 409: a 5xx would count as a backend error in the owner's alert.
    assert.equal(error.code, "aborted");
    assert.equal(error.httpErrorCode.status, 409);
    assert.equal(error.message, PAUSED.en);
    return true;
  });
  assert.equal(ran, false);
});

test("a callable that is on runs as before", async () => {
  const state = consoleWith({photo_posting: true});
  const handler = state.switches.pausable(
      "postNightPhoto", async (request, response) => ({
        echo: request.data, response,
      }));
  assert.deepEqual(
      await handler({data: 7}, "stream"), {echo: 7, response: "stream"},
      "with everything the SDK hands a callable");
});

// Taking a reaction back is removing what one shared.
test("a reaction can be taken back while reactions are paused", async () => {
  const state = consoleWith({comments_and_reactions: false});
  const handler = state.switches.pausable(
      "reactToNight", async (request) => request.data.emoji);

  assert.equal(await handler({data: {owner: "a", emoji: null}}), null);
  assert.equal(await handler({data: {owner: "a"}}), undefined);
  await assert.rejects(
      handler({data: {owner: "a", emoji: "beer"}}), {code: "aborted"});

  const comment = state.switches.pausable("addComment", async () => "sent");
  await assert.rejects(comment({data: {emoji: null}}), {code: "aborted"});
});

test("a profile photo can be removed while avatars are paused", async () => {
  const state = consoleWith({avatar_upload: false});
  const handler = state.switches.pausable("setAvatar", async () => "removed");

  assert.equal(await handler({data: {jpegBase64: null}}), "removed");
  for (const data of [{jpegBase64: "/9j/4AAQ"}, {}, undefined]) {
    await assert.rejects(handler({data}), {code: "aborted"});
  }
});

// The server writes the switches the document lacks, as on, so the owner only
// ever changes a value that is there. It must never write over one they set.
const firestoreWith = (stored, transaction) => {
  const db = {written: [], transactions: 0};
  const snapshot = async () => ({data: () => stored && {...stored}});
  db.doc = () => ({get: snapshot});
  db.runTransaction = async (body) => {
    db.transactions += 1;
    if (transaction instanceof Error) throw transaction;
    return body({
      get: snapshot,
      set: (ref, data, options) => db.written.push({data, options}),
    });
  };
  return db;
};
const everyField = [...new Set(Object.values(SWITCH_OF))].sort();

test("a missing document is filled in with every switch on", async () => {
  const db = firestoreWith(undefined);
  const fields = await readSwitches(db);
  assert.deepEqual(Object.keys(fields).sort(), everyField);
  assert.ok(Object.values(fields).every((value) => value === true));
  assert.deepEqual(db.written, [{data: fields, options: {merge: true}}]);
});

test("filling in never touches a value someone set", async () => {
  const db = firestoreWith({photo_posting: false, ai_reports: "false"});
  const fields = await readSwitches(db);
  assert.equal(fields.photo_posting, false);
  assert.equal(fields.ai_reports, "false");
  assert.equal(db.written.length, 1);
  const [{data}] = db.written;
  assert.equal("photo_posting" in data, false);
  assert.equal("ai_reports" in data, false);
  assert.ok(Object.values(data).every((value) => value === true));
});

test("a complete document is read and nothing is written", async () => {
  const complete = Object.fromEntries(everyField.map((field) => [field, true]));
  const db = firestoreWith({...complete, drink_lookup: false});
  assert.equal((await readSwitches(db)).drink_lookup, false);
  assert.equal(db.transactions, 0);
});

test("the document is still read when it cannot be filled in", async () => {
  const db = firestoreWith({photo_posting: false}, new Error("contention"));
  const warned = [];
  const fields = await readSwitches(db, {warn: (line) => warned.push(line)});
  assert.deepEqual(fields, {photo_posting: false});
  assert.equal(warned.length, 1);
});

test("a callable with no switch is handed back untouched", async () => {
  const state = consoleWith({deleteAccount: false, constructor: false});
  const handler = async () => "done";
  assert.equal(state.switches.pausable("deleteAccount", handler), handler);
  assert.equal(state.switches.pausable("constructor", handler), handler);
  assert.equal(await state.switches.isOff("deleteAccount"), false);
  assert.equal(await state.switches.isOff("constructor"), false);
  assert.equal(state.reads, 0, "nothing is read for a callable with no switch");
});

// The whole list, so that adding a switch is a decision made here too.
// Blocking, reporting, declining or cancelling a request, removing a friend,
// and deleting a photo, a comment or the account must never be in it: turning
// one off would leave someone unable to get away from another person or to
// take back what they shared.
test("only these callables can be turned off", () => {
  assert.deepEqual(Object.keys(SWITCH_OF).sort(), [
    "addComment", "lookupDrink", "matchContacts", "postNightPhoto",
    "reactToNight", "requestReport", "searchUsers", "sendFriendRequest",
    "setAvatar",
  ]);
});

test("the pause is said in Spanish when that is the first language", () => {
  const from = (language) =>
    pausedMessage({rawRequest: {headers: {"accept-language": language}}});
  assert.equal(from("es-MX,es;q=0.9,en;q=0.8"), PAUSED.es);
  assert.equal(from("es"), PAUSED.es);
  assert.equal(from("en-US,en;q=0.9,es;q=0.8"), PAUSED.en);
  assert.equal(from("ca-ES,ca;q=0.9,es;q=0.8"), PAUSED.en);
  assert.equal(from("et-EE"), PAUSED.en);
  assert.equal(from(undefined), PAUSED.en);
  assert.equal(pausedMessage({}), PAUSED.en);
  assert.equal(pausedMessage(undefined), PAUSED.en);
});

// A switch in the list that index.js never asks about would look like it works
// in the console and do nothing, and one asked about under another callable's
// name would turn the wrong thing off.
test("every switch in the list is wired to its own callable in index.js", () => {
  const code = readFileSync(`${__dirname}/index.js`, "utf8");
  // From an export to the first switch it asks about, never past the next
  // export.
  const direct = [...code.matchAll(new RegExp([
    "exports\\.(\\w+) = onCall\\(",
    "(?:(?!\\nexports\\.)[\\s\\S])*?",
    "switches\\.pausable\\(\\s*\"(\\w+)\"",
  ].join(""), "g"))];
  for (const [, exported, asked] of direct) {
    assert.equal(asked, exported, `${exported} asks about ${asked}`);
  }
  const shared = [...code.matchAll(
      /exports\.(\w+) = (?:social|pushing)Callable\(\s*"(\w+)"/g,
  )];
  for (const [, exported, named] of shared) {
    assert.equal(named, exported, `${exported} is built as ${named}`);
  }
  const wired = new Set([...direct, ...shared].map(([, exported]) => exported));
  for (const callable of Object.keys(SWITCH_OF)) {
    assert.ok(wired.has(callable), `${callable} never reaches switches.pausable`);
  }
  for (const shell of ["socialCallable", "pushingCallable"]) {
    const start = code.indexOf(`const ${shell} = `);
    assert.notEqual(start, -1, shell);
    const body = code.slice(start, code.indexOf("\n);", start));
    assert.ok(body.includes("switches.pausable(fn,"), shell);
  }
});
