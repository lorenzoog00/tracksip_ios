// Pins which iOS test runs get a second try: a hung simulator does, a failing
// test never does. Runs the real script against a stand-in for xcodebuild,
// with the time limits shrunk to seconds, and asks it for its verdict on the
// saved output of real CI runs in simulator-test-logs/.
import { describe, test } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";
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
const SWIFT_TESTING_FAILS = `echo "◇ Test run started."; echo "✘ Test ends() recorded an issue at NightTests.swift:12:5: Expectation failed: 1 == 2"; echo "✘ Test ends() failed after 0.1 seconds with 1 issue."; echo "Testing failed:"; echo "	ends() (NightTests.swift:12): Expectation failed"; echo "** TEST EXECUTE FAILED **"; exit 65`;
// Tests pass, then xcodebuild gives up with no failing test and no reason: the
// runner hang that xcodebuild left out of its output (PR 160, 164, 166).
const STALLS_SILENTLY = `echo "◇ Test run started."; echo "✔ Test ends() passed after 0.1 seconds."; echo "*** If you believe this error represents a bug, please attach the result bundle"; echo "** TEST EXECUTE FAILED **"; exit 65`;
// Goes quiet and ignores the request to stop, like an xcodebuild stuck on a wedged
// CoreSimulator: only kill -9 ends it.
const IGNORES_STOP = `trap '' TERM; echo "Testing started"; for i in $(seq 30); do sleep 1; done`;
// Goes quiet and leaves behind a process, outside its own tree, that keeps the
// output open and ignores the request to stop.
const LEAVES_OUTPUT_OPEN = `echo "Testing started"; ( ( trap '' TERM; sleep 30 ) & ); exec sleep 30`;
const FAILS_THEN_HANG_REPORTED = `echo "Testing started"; echo "Test case 'NightTests/ends()' failed on 'Clone 1' (0.1 seconds)"; echo "Testing failed:"; echo "siptrack (25498) encountered an error (The test runner hung before establishing connection.)"; echo "** TEST EXECUTE FAILED **"; exit 65`;

// Runs the script with a fake test command that does attempts[n - 1] on try n.
const run = (...attempts) => runWith({}, ...attempts);

// Runs the script as run does, with these variables added to its environment.
function runWith(env, ...attempts) {
  const tries = posix(join(mkdtempSync(join(tmpdir(), "simulator-tests-")), "tries"));
  const fake = [
    `echo "$TEST_ATTEMPT" >> "${tries}"`,
    ...attempts.map((body, i) => `if [ "$TEST_ATTEMPT" = ${i + 1} ]; then ${body}; fi`),
    "exit 99",
  ].join("\n");
  const started = Date.now();
  return new Promise((resolve) => {
    const child = spawn("bash", [script, "bash", "-c", `echo "parent $PPID"\n${fake}`], {
      env: { ...process.env, START_LIMIT: "3", SILENCE_LIMIT: "2", ATTEMPT_LIMIT: "5", POLL: "0.2", STOP_GRACE: "2", FLUSH_WAIT: "2", LIST_LIMIT: "2", ...env },
    });
    let out = "";
    child.stdout.on("data", (chunk) => (out += chunk));
    child.stderr.on("data", (chunk) => (out += chunk));
    const guard = setTimeout(() => child.kill("SIGKILL"), 50_000);
    child.on("close", (status) => {
      clearTimeout(guard);
      const count = existsSync(tries) ? readFileSync(tries, "utf8").trim().split(/\s+/).length : 0;
      resolve({ status, out, tries: count, seconds: (Date.now() - started) / 1000, script: child.pid });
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

  test("a test that failed before a hang fails the job, names the test and is not run again", async () => {
    const { status, out, tries } = await run(FAILS_THEN_GOES_QUIET, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 1);
    assert.match(out, /::error title=Tests failed, then the simulator hung - not run again::First try: nothing was printed for 2 s while testing, after these tests had failed: NightTests\/ends\(\)/);
    assert.doesNotMatch(out, /::warning/);
  });

  test("a failing test is not run again when xcodebuild also reports a hang", async () => {
    const { status, out, tries } = await run(FAILS_THEN_HANG_REPORTED, PASS);
    assert.equal(status, 65);
    assert.equal(tries, 1);
    assert.match(out, /after these tests had failed: NightTests\/ends\(\)/);
  });

  test("Swift Testing's own lines count as started, and its failures stop a retry", async () => {
    const { status, out, tries } = await run(SWIFT_TESTING_FAILS_THEN_GOES_QUIET, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 1);
    assert.match(out, /First try: nothing was printed for 2 s while testing, after these tests had failed: ends\(\)/);
  });

  test("a Swift Testing failure without parallel testing is never run again", async () => {
    const { status, out, tries } = await run(SWIFT_TESTING_FAILS, PASS);
    assert.equal(status, 65);
    assert.equal(tries, 1);
    assert.doesNotMatch(out, /::warning/);
  });

  test("tests that stop with exit 65 and no failing test or reason get one more try", async () => {
    const { status, out, tries } = await run(STALLS_SILENTLY, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.match(out, /::warning title=Simulator hung - running the tests again::First try: xcodebuild stopped the tests \(exit 65\) without naming a failing test or a reason\. No test had failed, so the tests run once more\./);
    assert.match(out, /passed on the second try/);
  });

  test("a real failure on the second try still fails the job", async () => {
    const { status, out, tries } = await run(STALLS_SILENTLY, FAIL);
    assert.equal(status, 65);
    assert.equal(tries, 2);
    assert.doesNotMatch(out, /passed on the second try/);
  });

  test("hanging, then failing a test and hanging, fails with the test named", async () => {
    const { status, out, tries } = await run(NEVER_STARTS, FAILS_THEN_GOES_QUIET, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 2);
    assert.match(out, /::error title=Tests failed on the second try::Second try: nothing was printed for 2 s while testing, after these tests had failed: NightTests\/ends\(\)/);
  });

  test("hanging twice fails with an error and no third try", async () => {
    const { status, out, tries } = await run(NEVER_STARTS, NEVER_STARTS, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 2);
    assert.match(out, /::error title=Simulator hung twice::Second try: no test had started after 3 s\./);
  });

  // The limits are 2 s of silence, 2 s to stop and 2 s for the output: each try
  // must end within them, whatever the test command or its leftovers do.
  test("a test command that ignores the request to stop is killed, and the next try runs", async () => {
    const { status, tries, seconds } = await run(IGNORES_STOP, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.ok(seconds < 25, `took ${seconds} s`);
  });

  // What the script waits on and kills is a subshell around the tests, never the tests
  // themselves: an xcodebuild stuck on a wedged simulator can outlive kill -9, and
  // waiting on it held a job for 56 minutes (PR 175).
  test("the tests run in a subshell of the script, not as its own child", async () => {
    const { out, script } = await run(PASS);
    const parent = Number(out.match(/parent (\d+)/)?.[1]);
    assert.ok(parent > 0, out);
    assert.notEqual(parent, script);
  });

  // On PR 193 (run 50146865777) each stop took minutes: pgrep, listing what to stop,
  // waited as long as the stuck xcodebuild did.
  test("a process listing that hangs is given up, and the next try runs", async () => {
    const bin = mkdtempSync(join(tmpdir(), "hanging-pgrep-"));
    writeFileSync(join(bin, "pgrep"), "#!/bin/bash\nsleep 30\n", { mode: 0o755 });
    const { status, tries, seconds, out } = await runWith(
      { PATH: `${bin}${delimiter}${process.env.PATH}` },
      `echo "tests $$"; ${IGNORES_STOP}`,
      PASS,
    );
    assert.equal(status, 0, out);
    assert.equal(tries, 2);
    assert.match(out, /Could not list what process \d+ started after 2 s/);
    assert.ok(seconds < 25, `took ${seconds} s`);
    // The tests themselves were still killed, through the pid the subshell wrote.
    const tests = out.match(/tests (\d+)/)?.[1];
    assert.ok(tests, out);
    assert.notEqual(spawnSync("bash", ["-c", `kill -0 ${tests}`]).status, 0, "the first try's tests are still running");
  });

  test("a leftover process that keeps the output open does not hold the script", async () => {
    const { status, tries, seconds } = await run(LEAVES_OUTPUT_OPEN, PASS);
    assert.equal(status, 0);
    assert.equal(tries, 2);
    assert.ok(seconds < 25, `took ${seconds} s`);
  });

  test("stopping silently twice fails with an error and no third try", async () => {
    const { status, out, tries } = await run(STALLS_SILENTLY, STALLS_SILENTLY, PASS);
    assert.equal(status, 1);
    assert.equal(tries, 2);
    assert.match(out, /::error title=Simulator hung twice::Second try: xcodebuild stopped the tests \(exit 65\)/);
  });
});

// The verdict on the saved output of real CI runs (see each file's first line).
function decide(status, name) {
  const log = posix(fileURLToPath(new URL(`./simulator-test-logs/${name}`, import.meta.url)));
  const result = spawnSync("bash", [script, "--decide", String(status), log], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

describe("run-simulator-tests.sh on real CI logs", () => {
  for (const name of ["stalled-mid-run-pr160.txt", "stalled-mid-run-pr164.txt", "stalled-mid-run-pr166.txt"]) {
    test(`${name}: tests stopped with no failing test, so one more try`, () => {
      assert.equal(decide(65, name), "retry xcodebuild stopped the tests (exit 65) without naming a failing test or a reason");
    });
  }

  test("hung-before-first-test-pr169.txt: the runner never connected, so one more try", () => {
    assert.equal(decide(65, "hung-before-first-test-pr169.txt"), "retry The test runner hung before establishing connection");
  });

  test("failing-test-2026-12-08.txt: a real failing test is never run again", () => {
    assert.equal(decide(65, "failing-test-2026-12-08.txt"), "fail");
  });

  test("a passing run passes, and an unexplained exit other than 65 fails without a retry", () => {
    assert.equal(decide(0, "stalled-mid-run-pr166.txt"), "pass");
    assert.equal(decide(1, "stalled-mid-run-pr166.txt"), "fail");
  });
});

// The workflow around the script: the Test step has a limit of its own, nothing that
// needs a working simulator runs after it failed, and the uploads cannot stall the job.
describe("ci.yml around the iOS tests", () => {
  const workflow = readFileSync(fileURLToPath(new URL("../.github/workflows/ci.yml", import.meta.url)), "utf8");
  // The text of one step, from its name to the next step.
  const step = (name) => {
    const start = workflow.indexOf(`- name: ${name}`);
    assert.notEqual(start, -1, `no step named ${name}`);
    const end = workflow.indexOf("\n      - ", start + 1);
    return workflow.slice(start, end === -1 ? undefined : end);
  };

  test("the Test step stops within its own limit", () => {
    assert.match(step("Test"), /id: test\n/);
    assert.match(step("Test"), /timeout-minutes: \d+/);
  });

  test("the walkthrough runs only after the unit tests passed", () => {
    assert.match(step("Walk through the app (UI test)"), /steps\.test\.outcome == 'success'/);
  });

  test("every upload has a short limit", () => {
    for (const name of ["Upload screenshots", "Copy test results", "Upload test results"]) {
      assert.match(step(name), /timeout-minutes: [1-9]\n/, name);
    }
  });
});
