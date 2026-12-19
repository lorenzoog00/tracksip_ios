import test from "node:test";
import assert from "node:assert/strict";
import {
  plan, apply, describePlan, desiredPolicies, errorLogFilter, maskEmail,
  parseArgs, policyDifferences, PROJECT,
} from "./setup-ops.mjs";

// setup-ops changes production, so the part pinned here is the plan: what a
// run would change given what production holds. Google is faked; the fake
// returns the shapes the client libraries return (enums as strings, Durations
// as {seconds: "…"}, BoolValues as {value: …}).

const EMAIL = "owner@example.com";
const projectName = `projects/${PROJECT}`;
const databaseName = `${projectName}/databases/(default)`;

/// A fake of the Google APIs that keeps state, so applying then planning again
/// shows whether a second run would change anything.
function fakeGoogle(state = {}) {
  const s = {
    database: {
      name: databaseName,
      pointInTimeRecoveryEnablement: "POINT_IN_TIME_RECOVERY_DISABLED",
      deleteProtectionState: "DELETE_PROTECTION_DISABLED",
    },
    schedules: [],
    channels: [],
    policies: [],
    calls: [],
    ...state,
  };
  let next = 1;
  // What the API gives back: Durations as {seconds: "…", nanos: 0}.
  const asReturned = (value) => JSON.parse(JSON.stringify(value, (key, v) =>
    v && typeof v === "object" && typeof v.seconds === "number" ? {seconds: String(v.seconds), nanos: 0} : v));
  return {
    state: s,
    async getDatabase() { return structuredClone(s.database); },
    async updateDatabase({database, updateMask}) {
      s.calls.push(["updateDatabase", updateMask.paths]);
      s.database = {...s.database, ...database};
    },
    async listBackupSchedules() { return structuredClone(s.schedules); },
    async createBackupSchedule({backupSchedule}) {
      s.calls.push(["createBackupSchedule"]);
      s.schedules.push({name: `${databaseName}/backupSchedules/${next++}`, ...asReturned(backupSchedule)});
    },
    async updateBackupSchedule({backupSchedule}) {
      s.calls.push(["updateBackupSchedule"]);
      const schedule = s.schedules.find((x) => x.name === backupSchedule.name);
      Object.assign(schedule, asReturned(backupSchedule));
    },
    async listNotificationChannels() { return structuredClone(s.channels); },
    async createNotificationChannel({notificationChannel}) {
      s.calls.push(["createNotificationChannel"]);
      const created = {name: `${projectName}/notificationChannels/${next++}`, ...notificationChannel};
      s.channels.push(created);
      return created;
    },
    async updateNotificationChannel({notificationChannel}) {
      s.calls.push(["updateNotificationChannel"]);
      Object.assign(s.channels.find((x) => x.name === notificationChannel.name), notificationChannel);
    },
    async listAlertPolicies() { return structuredClone(s.policies); },
    async createAlertPolicy({alertPolicy}) {
      s.calls.push(["createAlertPolicy", alertPolicy.displayName, alertPolicy.notificationChannels]);
      s.policies.push({name: `${projectName}/alertPolicies/${next++}`, ...asReturned(alertPolicy)});
    },
    async updateAlertPolicy({alertPolicy}) {
      s.calls.push(["updateAlertPolicy", alertPolicy.displayName]);
      const index = s.policies.findIndex((x) => x.name === alertPolicy.name);
      s.policies[index] = asReturned(alertPolicy);
    },
  };
}

const actions = (items) => Object.fromEntries(items.map((item) => [item.area, item.action]));
const changes = (items) => items.filter((item) => item.action !== "ok");

/// Production as `apply` leaves it, with the email channel already there.
function configured() {
  const channel = {name: `${projectName}/notificationChannels/7`, type: "email", labels: {email_address: EMAIL}, enabled: {value: true}};
  return {
    database: {
      name: databaseName,
      pointInTimeRecoveryEnablement: "POINT_IN_TIME_RECOVERY_ENABLED",
      deleteProtectionState: "DELETE_PROTECTION_ENABLED",
    },
    schedules: [{name: `${databaseName}/backupSchedules/1`, dailyRecurrence: {}, retention: {seconds: "604800", nanos: 0}}],
    channels: [channel],
    policies: desiredPolicies(channel.name).map(({policy}, i) => ({
      name: `${projectName}/alertPolicies/${i}`,
      ...JSON.parse(JSON.stringify(policy)),
    })),
  };
}

test("production as it is today: everything is to be made", async () => {
  const items = await plan(fakeGoogle(), {email: EMAIL});
  assert.deepEqual(items.map((item) => item.action), ["update", "create", "create", "create", "create"]);
  assert.deepEqual(items[0].request.updateMask.paths, ["point_in_time_recovery_enablement", "delete_protection_state"]);
});

test("a dry run only reads", async () => {
  const google = fakeGoogle();
  await plan(google, {email: EMAIL});
  assert.deepEqual(google.state.calls, []);
});

test("applying, then planning again, finds nothing to change", async () => {
  const google = fakeGoogle();
  await apply(google, await plan(google, {email: EMAIL}), () => {});
  const again = await plan(google, {email: EMAIL});
  assert.deepEqual(changes(again), []);
  assert.equal(google.state.channels.length, 1);
  assert.equal(google.state.policies.length, 2);
  assert.equal(google.state.schedules.length, 1);
});

test("a second apply creates nothing twice", async () => {
  const google = fakeGoogle();
  await apply(google, await plan(google, {email: EMAIL}), () => {});
  const callsAfterFirst = google.state.calls.length;
  await apply(google, await plan(google, {email: EMAIL}), () => {});
  assert.equal(google.state.calls.length, callsAfterFirst);
});

test("alerts created in the same run email the channel created in that run", async () => {
  const google = fakeGoogle();
  await apply(google, await plan(google, {email: EMAIL}), () => {});
  const channel = google.state.channels[0].name;
  const created = google.state.calls.filter(([call]) => call === "createAlertPolicy");
  assert.equal(created.length, 2);
  for (const [, , channels] of created) assert.deepEqual(channels, [channel]);
});

test("a configured project is left alone", async () => {
  const items = await plan(fakeGoogle(configured()), {email: EMAIL});
  assert.deepEqual(changes(items), []);
});

test("only the database setting that is off gets turned on", async () => {
  const state = configured();
  state.database.deleteProtectionState = "DELETE_PROTECTION_DISABLED";
  const [database] = await plan(fakeGoogle(state), {email: EMAIL});
  assert.equal(database.action, "update");
  assert.deepEqual(database.request.updateMask.paths, ["delete_protection_state"]);
});

test("a daily backup kept for another length is changed, not doubled", async () => {
  const state = configured();
  state.schedules = [{name: `${databaseName}/backupSchedules/1`, dailyRecurrence: {}, retention: {seconds: "1209600", nanos: 0}}];
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  const backup = items.find((item) => item.area === "Daily Firestore backup");
  assert.equal(backup.action, "update");
  assert.deepEqual(backup.details, ["retention: 14 days -> 7 days"]);
});

test("a weekly backup is not taken for the daily one", async () => {
  const state = configured();
  state.schedules = [{name: `${databaseName}/backupSchedules/1`, weeklyRecurrence: {day: "MONDAY"}, retention: {seconds: "604800", nanos: 0}}];
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  assert.equal(items.find((item) => item.area === "Daily Firestore backup").action, "create");
});

test("the owner's channel is found whatever the address's case", async () => {
  const state = configured();
  state.channels[0].labels.email_address = "Owner@Example.com";
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  assert.deepEqual(changes(items), []);
});

test("a disabled channel is turned on, not created again", async () => {
  const state = configured();
  state.channels[0].enabled = {value: false};
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  const channel = items.find((item) => item.area.startsWith("Email channel"));
  assert.equal(channel.action, "update");
  assert.equal(channel.request.notificationChannel.name, state.channels[0].name);
});

test("another email's channel is not reused", async () => {
  const state = configured();
  state.channels[0].labels.email_address = "someone-else@example.com";
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  assert.equal(items.find((item) => item.area.startsWith("Email channel")).action, "create");
  // The alerts would move to the new channel.
  assert.deepEqual(items.slice(3).map((item) => item.action), ["update", "update"]);
});

test("an alert renamed in the console is found by its label and renamed back", async () => {
  const state = configured();
  state.policies[0].displayName = "renamed by hand";
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  const policyItems = items.slice(3);
  assert.deepEqual(policyItems.map((item) => item.action), ["update", "ok"]);
  assert.equal(policyItems[0].request.alertPolicy.name, state.policies[0].name);
});

test("an alert made by hand with the same name is adopted, not duplicated", async () => {
  const state = configured();
  delete state.policies[1].userLabels;
  const items = await plan(fakeGoogle(state), {email: EMAIL});
  assert.equal(items[4].action, "update");
  assert.equal(items[4].request.alertPolicy.name, state.policies[1].name);
});

test("a changed rate limit or duration shows up as a difference", async () => {
  const [errors, stopped] = desiredPolicies("c");
  const fasterEmails = structuredClone(errors.policy);
  fasterEmails.alertStrategy.notificationRateLimit.period = {seconds: "300", nanos: 0};
  assert.deepEqual(policyDifferences(fasterEmails, errors.policy), ["rateLimit: 300 -> 3600"]);

  const shorter = structuredClone(stopped.policy);
  shorter.conditions[0].conditionAbsent.duration = "600s";
  assert.deepEqual(policyDifferences(shorter, stopped.policy), ["conditions differ (filter, duration or aggregation)"]);
});

test("an alert disabled in the console is turned back on", () => {
  const [errors] = desiredPolicies("c");
  const off = {...structuredClone(errors.policy), enabled: {value: false}};
  assert.deepEqual(policyDifferences(off, errors.policy), ["enabled: false -> true"]);
});

test("the error alert covers functions and their scheduled jobs, at most one email an hour", () => {
  const [errors] = desiredPolicies("c");
  const filter = errors.policy.conditions[0].conditionMatchedLog.filter;
  assert.match(filter, /^severity>=ERROR/);
  assert.match(filter, /cloud_run_revision/);
  assert.match(filter, /cloud_scheduler_job/);
  assert.equal(errors.policy.alertStrategy.notificationRateLimit.period.seconds, 3600);
});

test("known noise is dropped from the error filter", () => {
  const filter = errorLogFilter([{why: "test", filter: 'textPayload:"harmless"'}]);
  assert.match(filter, /\nAND NOT \(textPayload:"harmless"\)$/);
});

test("the pushLiveActivities alert waits 30 minutes over the whole service", () => {
  const [, stopped] = desiredPolicies("c");
  const absent = stopped.policy.conditions[0].conditionAbsent;
  assert.match(absent.filter, /service_name="pushliveactivities"/);
  assert.equal(absent.duration.seconds, 30 * 60);
  // Summed across revisions: a deploy must not look like the job stopping.
  assert.equal(absent.aggregations[0].crossSeriesReducer, "REDUCE_SUM");
});

test("the email address is never printed whole", async () => {
  const items = await plan(fakeGoogle(), {email: "someone.private@gmail.com"});
  const text = describePlan(items);
  assert.doesNotMatch(text, /someone\.private/);
  assert.match(text, /s\*\*\*@gmail\.com/);
  assert.equal(maskEmail("nobody"), "***");
});

test("the dry run says nothing was changed", async () => {
  const text = describePlan(await plan(fakeGoogle(), {email: EMAIL}));
  assert.match(text, /5 change\(s\) would be made\. Nothing was changed/);
  assert.match(describePlan(await plan(fakeGoogle(configured()), {email: EMAIL})), /Nothing to change\./);
});

test("an email is required", async () => {
  await assert.rejects(plan(fakeGoogle(), {}), /--email/);
});

test("arguments: dry run unless --apply", () => {
  assert.deepEqual(parseArgs(["--email", EMAIL]), {apply: false, email: EMAIL, project: PROJECT});
  assert.equal(parseArgs([`--email=${EMAIL}`, "--apply"]).apply, true);
  assert.throws(() => parseArgs(["--aply"]), /unknown argument/);
});

test("plan areas are unique, so the report reads one line per thing", async () => {
  const items = await plan(fakeGoogle(), {email: EMAIL});
  assert.equal(Object.keys(actions(items)).length, items.length);
});
