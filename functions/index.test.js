const {test} = require("node:test");
const assert = require("node:assert/strict");
const {readFileSync} = require("node:fs");

// The handlers build their Firestore and Auth clients at call time, and the
// unit and emulator tests inject an already-built `db`, so nothing here ever
// exercised index.js's own wiring. firebase-admin 14 removed the namespaced
// API, and `admin.firestore()` kept parsing, linting and deploying cleanly —
// then threw "admin.firestore is not a function" on the first real request,
// which reached the app as a bare "Internal" with a green CI behind it.
// Refusing an oversized prompt is correct; charging a report for the refusal
// is not. `generateReport` reserves the quota inside its own transaction
// before it ever calls `generate`, so the guard has to run ahead of it or the
// caller pays for a request that was never sent.
test("an oversized prompt is refused before any quota is reserved", () => {
  const code = readFileSync(`${__dirname}/index.js`, "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/\/\/.*$/gm, "");
  const guard = code.indexOf("assertPromptFits");
  const reserve = code.indexOf("generateReport({");
  assert.notEqual(guard, -1, "index.js no longer guards the prompt size");
  assert.notEqual(reserve, -1, "generateReport call not found");
  assert.ok(
      guard < reserve,
      "assertPromptFits must run before generateReport, which reserves the " +
      "quota before it builds or sends anything",
  );
});

test("index.js does not use the admin API removed in firebase-admin 14", () => {
  // Comments are stripped first: prose that merely names the old calls, such
  // as the note in index.js explaining this very rule, is not a usage.
  const code = readFileSync(`${__dirname}/index.js`, "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/\/\/.*$/gm, "");
  const removed = /\badmin\s*\.\s*(firestore|auth|storage|database)\s*\(/;
  assert.equal(
      removed.test(code),
      false,
      "use getFirestore()/getAuth() from firebase-admin/<service> instead",
  );
});

test("index.js imports the modular admin entry points it needs", () => {
  const source = readFileSync(`${__dirname}/index.js`, "utf8");
  for (const entry of [
    "firebase-admin/app",
    "firebase-admin/firestore",
    "firebase-admin/auth",
  ]) {
    assert.ok(source.includes(entry), `missing require of ${entry}`);
  }
});

test("the major version of firebase-admin still matches this import style", () => {
  const pkg = JSON.parse(readFileSync(`${__dirname}/package.json`, "utf8"));
  const range = pkg.dependencies["firebase-admin"];
  const major = Number(String(range).replace(/^[^0-9]*/, "").split(".")[0]);
  // A downgrade below 14 would not break these imports, but an upgrade past
  // the next major could move them again — fail loudly rather than at runtime.
  assert.ok(major >= 14, `firebase-admin ${range} predates the modular-only API`);
  assert.ok(major <= 14, `firebase-admin ${range} is newer than this was checked against`);
});

// Vision reports a per-image failure in the result, not as a throw;
// verdictOf turns it into a bad-image error a night photo treats as final.
test("safeSearch reads its verdict through avatar.verdictOf", () => {
  const code = readFileSync(`${__dirname}/index.js`, "utf8")
      .replace(/\/\*[\s\S]*?\*\//g, "")
      .replace(/\/\/.*$/gm, "");
  const body = code.slice(code.indexOf("const safeSearch = async"));
  assert.match(body.slice(0, body.indexOf("};")), /return verdictOf\(result\);/);
});

// The deployed options, as firebase-functions reports them to the deploy.
test("the night cleanup triggers retry and photo posts run 16 at a time", () => {
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-index";
  const functions = require("./index.js");
  // A transient Storage or Firestore error must not leave an incognito or
  // deleted night's photos behind; the handlers are idempotent.
  for (const name of ["cleanupThreads", "cleanupEndedThread"]) {
    assert.equal(functions[name].__endpoint.eventTrigger.retry, true, name);
  }
  // Each post holds ~10 MB; 80 at once would not fit in 512 MiB.
  const post = functions.postNightPhoto.__endpoint;
  assert.equal(post.concurrency, 16);
  assert.equal(post.availableMemoryMb, 512);
});
