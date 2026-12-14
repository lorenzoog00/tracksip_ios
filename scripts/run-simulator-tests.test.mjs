// Pins which iOS test runs get a second try: a hung simulator does, a failing
// test never does. Runs the real script against a stand-in for xcodebuild,
// with the time limits shrunk to seconds.
import { describe, test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const posix = (path) => path.replace(/\\/g, "/");
const script = posix(fileURLToPath(new URL("./run-simulator-tests.sh", import.meta.url)));

const PASS = `echo "Testing started"; echo "Test case 'NightTests/ends()' passed on 'Clone 1' (0.1 seconds)"; exit 0`;
const FAIL = `echo "Testing started"; echo "Test case 'NightTests/ends()' failed on 'Clone 1' (0.1 seconds)"; echo "** TEST EXECUTE FAILED **"; exit 65`;
const NEVER_CONNECTS = `echo "siptrack (25498) encountered an error (The test runner hung before establishing connection.)"; exit 65`;
const TIMES_OUT_PREPARING = `echo "Testing started"; echo "Test case 'NightTests/ends()' passed on 'Clone 1' (0.1 seconds)"; echo "Testing failed:"; echo "rendersTheBar() encountered an error (The test runner timed out while preparing to run tests.)"; echo "** TEST EXECUTE FAILED **"; exit 65`;
const GOES_QUIET = `echo "Testing started"; echo "Test case 'NightTests/ends()' passed on 'Clone 1' (0.1 seconds)"; exec sleep 30`;
const FAILS_THEN_GOES_QUIET = `echo "Testing started"; echo "Test case 'NightTests/ends()' failed on 'Clone 1' (0.1 seconds)"; exec sleep 30`;
const NEVER_STARTS = `exec sleep 30`;
const NEVER_FINISHES = `echo "Testing started"; while true; do echo "Test case 'NightTests/ends()' passed on 'Clone 1' (0.1 seconds)"; sleep 0.5; done`;
const CRASHES = `echo "Testing started"; exit 133`;
// Swift Testing's own output, as printed without parallel testing.
const SWIFT_TESTING_FAILS_THEN_GOES_QUIET = `echo "◇ Test run started."; echo "✘ Test ends() failed after 0.1 seconds with 1 issue."; exec sleep 30`;

// Runs the script with a fake test command that does attempts[n - 1] on try n.
function run(...attempts) {
  const tries = posix(join(mkdtempSync(join(tmpdir(), "simulator-tests-")), "tries"));
  const fake = [
    `echo "$TEST_ATTEMPT" >> "${tries}"`,
    ...attempts.map((body, i) => `if [ "$TEST_ATTEMPT" = ${i + 1} ]; then ${body}; fi`),
    "exit 99",
  ].join("\n");
  return new Promise((resolve) => {
    const child = spawn("bash", [script, "bash", "-c", fake], {
      env: { ...process.env, START_LIMIT: "3", SILENCE_LIMIT: "2", ATTEMPT_LIMIT: "5", POLL: "0.2", STOP_GRACE: "2", FLUSH_WAIT: "2" },
    });
    let out = "";
    child.stdout.on("data", (chunk) => (out += chunk));
    child.stderr.on("data", (chunk) => (out += chunk));
    const guard = setTimeout(() => child.kill("SIGKILL"), 50_000);
    child.on("close", (status) => {
      clearTimeout(guard);
      const count = existsSync(tries) ? readFileSync(tries, "utf8").trim().split(/\s+/).length : 0;
      resolve({ status, out, tries: count });
    });
  });
}

describe("run-simulator-tests.sh", { concurrency: true, timeout: 60_000 }, () => {
  test("a passing run runs once and its output reaches the log", async () => {
    const { status, out, tries } = await run(PASS);
    assert.equal(status, 0);
    assert.equal(tries, 1);
    assert.match(out, /Test case 'NightTests\/ends\(\)' passed/);
    assert.doesNotMatch(out, /::warning/);
  });

  test("a failing test is never run again", async () => {
    const { status, out, tries } = await run(FAIL, PASS);
    assert.equal(status, 65);
    assert.equal(tries, 1);
    assert.doesNotMatch(out, /::warning/);
  });

  test("a test runner that never connects gets one more try", async () => {
    const { status, out, tries } = await run(NEVER_CONNECTS, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /::warning title=Simulator hung - running the tests again::First try: The test runner hung before establishing connection\./);
    assert.match(out, /passed on the second try/);
  });

  test("a test runner that times out while preparing, after some tests passed, gets one more try", async () => {
    const { status, out, tries } = await run(TIMES_OUT_PREPARING, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /First try: The test runner timed out while preparing to run tests\./);
  });

  test("a run that goes quiet halfway is stopped and run again", async () => {
    const { status, out, tries } = await run(GOES_QUIET, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /nothing was printed for 2 s while testing/);
  });

  test("a run where no test starts is stopped and run again", async () => {
    const { status, out, tries } = await run(NEVER_STARTS, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /no test had started after 3 s/);
  });

  test("a run that keeps printing but never finishes is stopped and run again", async () => {
    const { status, out, tries } = await run(NEVER_FINISHES, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /the tests had not finished after 5 s/);
  });

  test("a crash of the test command gets one more try", async () => {
    const { status, out, tries } = await run(CRASHES, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /crashed \(exit 133\)/);
  });

  test("tests that failed before a hang are named, and a failure on the second try still fails", async () => {
    const { status, out, tries } = await run(FAILS_THEN_GOES_QUIET, FAIL);
    assert.equal(status, 65);
    assert.equal(tries, 2);
    assert.match(out, /Before that these tests failed, check them in the log: NightTests\/ends\(\)/);
  });

  test("Swift Testing's own lines count as started, and its failures are named", async () => {
    const { status, out, tries } = await run(SWIFT_TESTING_FAILS_THEN_GOES_QUIET, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /First try: nothing was printed for 2 s while testing\. Before that these tests failed, check them in the log: ends\(\)/);
  });

  test("hanging twice fails with an error and no third try", async () => {
    const { status, out, tries } = await run(NEVER_STARTS, NEVER_STARTS, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 2);
    assert.match(out, /::error title=Simulator hung twice::Second try: no test had started after 3 s\./);
  });
});
