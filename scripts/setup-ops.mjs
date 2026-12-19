#!/usr/bin/env node
//
// Puts the production backend's safety settings in place, and keeps them there:
//
// - Firestore point-in-time recovery (7 days) and delete protection.
// - A daily Firestore backup, kept 7 days.
// - An email notification channel for the owner.
// - An alert on any ERROR log from the functions or their scheduled jobs, at
//   most one email an hour.
// - An alert when `pushLiveActivities`, which runs every 5 minutes, has not
//   run for 30 minutes.
//
// Without --apply it only reads production and prints what it would change.
// It can run any number of times: whatever is already as wanted is left alone,
// so a second run changes nothing.
//
//   node scripts/setup-ops.mjs --email <address>            # dry run
//   node scripts/setup-ops.mjs --email <address> --apply    # change production
//
// Credentials are Application Default Credentials
// (`gcloud auth application-default login`). The Google client libraries live
// in scripts/node_modules (`npm ci --prefix scripts`); the tests need none of
// them, so they are only loaded by `googleGateway`.
//
// The email address is an argument and never part of the repo. The script
// prints it masked.

import {pathToFileURL} from "node:url";

export const PROJECT = "device-streaming-8326abff";
export const DATABASE = "(default)";

const DAY = 24 * 60 * 60;
const BACKUP_RETENTION_SECONDS = 7 * DAY;

/// Every alert this script owns carries these labels, so it finds its own
/// alerts again even after someone renames one in the console.
const MANAGED_BY = "setup-ops";

/// ERROR logs that are known and harmless, left out of the error alert.
/// Each entry is a Cloud Logging filter clause; the alert drops any entry that
/// matches one. Say why next to it, so the next person can tell when it may go.
///
/// Empty on purpose: from 2026-12-04 to 2026-12-18 production logged two
/// errors, both Cloud Scheduler 404s (endIdleNights and pushLiveActivities)
/// at a moment their function was being redeployed. Worth watching, not yet
/// worth hiding.
export const KNOWN_NOISE = [
  // {why: "…", filter: 'resource.type="cloud_scheduler_job" AND jsonPayload.debugInfo:"URL_ERROR-ERROR_NOT_FOUND"'},
];

/// Which logs count as "the backend failed": the functions (2nd gen run on
/// Cloud Run and label their logs `goog-managed-by=cloudfunctions`; 1st gen
/// log as `cloud_function`) and the Cloud Scheduler jobs that start the
/// scheduled ones (`firebase-schedule-<name>-<region>`).
export function errorLogFilter(noise = KNOWN_NOISE) {
  const lines = [
    "severity>=ERROR",
    "AND (",
    '  (resource.type="cloud_run_revision" AND labels."goog-managed-by"="cloudfunctions")',
    '  OR resource.type="cloud_function"',
    '  OR (resource.type="cloud_scheduler_job" AND resource.labels.job_id:"firebase-schedule-")',
    ")",
  ];
  for (const {filter} of noise) lines.push(`AND NOT (${filter})`);
  return lines.join("\n");
}

/// The two alerts, in the shape the Monitoring API takes. `channelName` is the
/// email channel's resource name, or null before it exists (dry run).
export function desiredPolicies(channelName, noise = KNOWN_NOISE) {
  const channels = channelName ? [channelName] : [];
  return [
    {
      key: "backend-errors",
      policy: {
        displayName: "Tracksip: backend logged an error",
        userLabels: {"managed-by": MANAGED_BY, "setup-ops-key": "backend-errors"},
        documentation: {
          mimeType: "text/markdown",
          content:
            "A function or one of its scheduled jobs wrote an ERROR log. " +
            "Open Logs Explorer with this alert's filter to read it. " +
            "At most one email an hour; known noise is listed in KNOWN_NOISE in scripts/setup-ops.mjs.",
        },
        combiner: "OR",
        enabled: {value: true},
        conditions: [{
          displayName: "ERROR log from the functions or their scheduled jobs",
          conditionMatchedLog: {filter: errorLogFilter(noise)},
        }],
        alertStrategy: {
          notificationRateLimit: {period: {seconds: 60 * 60}},
          autoClose: {seconds: 60 * 60},
        },
        notificationChannels: channels,
      },
    },
    {
      key: "push-live-activities-stopped",
      policy: {
        displayName: "Tracksip: pushLiveActivities stopped running",
        userLabels: {"managed-by": MANAGED_BY, "setup-ops-key": "push-live-activities-stopped"},
        documentation: {
          mimeType: "text/markdown",
          content:
            "pushLiveActivities runs every 5 minutes and has not been called for 30. " +
            "Live Activities on lock screens stop updating. Check the Cloud Scheduler job " +
            "firebase-schedule-pushLiveActivities-us-central1 and the function's last deploy.",
        },
        combiner: "OR",
        enabled: {value: true},
        conditions: [{
          displayName: "No request to pushLiveActivities for 30 minutes",
          conditionAbsent: {
            filter:
              'metric.type="run.googleapis.com/request_count" AND resource.type="cloud_run_revision" ' +
              'AND resource.labels.service_name="pushliveactivities"',
            // One series for the whole service, so a new revision (every deploy)
            // does not leave the old revision's series "absent".
            aggregations: [{
              alignmentPeriod: {seconds: 5 * 60},
              perSeriesAligner: "ALIGN_SUM",
              crossSeriesReducer: "REDUCE_SUM",
            }],
            duration: {seconds: 30 * 60},
            trigger: {count: 1},
          },
        }],
        alertStrategy: {autoClose: {seconds: 60 * 60}},
        notificationChannels: channels,
      },
    },
  ];
}

// --- Reading what the API returns -------------------------------------------

/// A Duration as seconds, whichever shape it comes in: {seconds: "3600"},
/// {seconds: 3600}, "3600s", or missing.
export function seconds(duration) {
  if (duration == null) return null;
  if (typeof duration === "string") return Number.parseFloat(duration);
  if (typeof duration === "number") return duration;
  return Number(duration.seconds ?? 0) + Number(duration.nanos ?? 0) / 1e9;
}

/// A google.protobuf.BoolValue, which the API leaves unset to mean true.
function boolValue(value) {
  if (value == null) return true;
  if (typeof value === "object") return value.value !== false;
  return value !== false;
}

/// The fields of an alert this script manages, in one comparable shape.
export function policyEssentials(policy) {
  return {
    displayName: policy.displayName ?? "",
    setupOpsLabel: policy.userLabels?.["setup-ops-key"] ?? null,
    combiner: policy.combiner ?? "",
    enabled: boolValue(policy.enabled),
    documentation: policy.documentation?.content ?? "",
    notificationChannels: [...(policy.notificationChannels ?? [])].sort(),
    rateLimit: seconds(policy.alertStrategy?.notificationRateLimit?.period),
    autoClose: seconds(policy.alertStrategy?.autoClose),
    conditions: (policy.conditions ?? []).map((condition) => {
      if (condition.conditionMatchedLog) {
        return {kind: "matched log", displayName: condition.displayName ?? "", filter: condition.conditionMatchedLog.filter ?? ""};
      }
      if (condition.conditionAbsent) {
        const absent = condition.conditionAbsent;
        const aggregation = absent.aggregations?.[0] ?? {};
        return {
          kind: "absent",
          displayName: condition.displayName ?? "",
          filter: absent.filter ?? "",
          duration: seconds(absent.duration),
          alignmentPeriod: seconds(aggregation.alignmentPeriod),
          perSeriesAligner: aggregation.perSeriesAligner ?? "",
          crossSeriesReducer: aggregation.crossSeriesReducer ?? "",
          triggerCount: absent.trigger?.count ?? 1,
        };
      }
      return {kind: "other", displayName: condition.displayName ?? ""};
    }),
  };
}

const sameJson = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// --- Planning: what would change ---------------------------------------------
//
// Each plan function takes what production holds now and returns one item:
// {area, action: "ok" | "create" | "update", details: [...], request}.
// `request` is what `apply` sends. Nothing here calls Google.

export function planDatabase(database, name) {
  const pitr = database.pointInTimeRecoveryEnablement === "POINT_IN_TIME_RECOVERY_ENABLED";
  const protectedFromDelete = database.deleteProtectionState === "DELETE_PROTECTION_ENABLED";
  const paths = [];
  const details = [];
  const update = {name};
  if (!pitr) {
    paths.push("point_in_time_recovery_enablement");
    update.pointInTimeRecoveryEnablement = "POINT_IN_TIME_RECOVERY_ENABLED";
    details.push("point-in-time recovery: off -> on (7 days)");
  }
  if (!protectedFromDelete) {
    paths.push("delete_protection_state");
    update.deleteProtectionState = "DELETE_PROTECTION_ENABLED";
    details.push("delete protection: off -> on");
  }
  if (paths.length === 0) {
    return {area: `Firestore database ${DATABASE}`, action: "ok", details: ["point-in-time recovery on, delete protection on"]};
  }
  return {
    area: `Firestore database ${DATABASE}`,
    action: "update",
    details,
    request: {kind: "updateDatabase", database: update, updateMask: {paths}},
  };
}

export function planBackupSchedule(schedules, parent) {
  const daily = schedules.filter((schedule) => schedule.dailyRecurrence);
  const area = "Daily Firestore backup";
  const keptFor = (schedule) => `${seconds(schedule.retention) / DAY} days`;
  const right = daily.find((schedule) => seconds(schedule.retention) === BACKUP_RETENTION_SECONDS);
  if (right) return {area, action: "ok", details: [`daily, kept ${keptFor(right)}`]};
  if (daily.length > 0) {
    // Firestore allows one daily schedule per database: change it.
    const schedule = daily[0];
    return {
      area,
      action: "update",
      details: [`retention: ${keptFor(schedule)} -> 7 days`],
      request: {
        kind: "updateBackupSchedule",
        backupSchedule: {name: schedule.name, retention: {seconds: BACKUP_RETENTION_SECONDS}},
        updateMask: {paths: ["retention"]},
      },
    };
  }
  return {
    area,
    action: "create",
    details: ["daily backup schedule, each backup kept 7 days"],
    request: {
      kind: "createBackupSchedule",
      parent,
      backupSchedule: {dailyRecurrence: {}, retention: {seconds: BACKUP_RETENTION_SECONDS}},
    },
  };
}

export function maskEmail(email) {
  const [user, domain] = String(email).split("@");
  if (!domain) return "***";
  return `${user.slice(0, 1)}***@${domain}`;
}

/// Finds the owner's email channel. Returns the plan item and the channel's
/// name when it already exists (null until `apply` creates it).
export function planChannel(channels, email, projectName) {
  const area = `Email channel for ${maskEmail(email)}`;
  const wanted = email.trim().toLowerCase();
  const matching = channels.filter((channel) =>
    channel.type === "email" &&
    String(channel.labels?.email_address ?? "").trim().toLowerCase() === wanted);
  const enabled = matching.find((channel) => boolValue(channel.enabled));
  if (enabled) return {item: {area, action: "ok", details: ["exists and is enabled"]}, channelName: enabled.name};
  if (matching.length > 0) {
    const channel = matching[0];
    return {
      item: {
        area,
        action: "update",
        details: ["enabled: no -> yes"],
        request: {
          kind: "updateNotificationChannel",
          notificationChannel: {name: channel.name, enabled: {value: true}},
          updateMask: {paths: ["enabled"]},
        },
      },
      channelName: channel.name,
    };
  }
  return {
    item: {
      area,
      action: "create",
      details: ["email notification channel"],
      request: {
        kind: "createNotificationChannel",
        name: projectName,
        notificationChannel: {
          type: "email",
          displayName: "Tracksip owner",
          labels: {email_address: email.trim()},
          enabled: {value: true},
        },
      },
    },
    channelName: null,
  };
}

/// What differs between an alert in production and the wanted one, as lines.
export function policyDifferences(current, wanted) {
  const a = policyEssentials(current);
  const b = policyEssentials(wanted);
  const lines = [];
  for (const field of Object.keys(b)) {
    if (sameJson(a[field], b[field])) continue;
    if (field === "conditions") lines.push("conditions differ (filter, duration or aggregation)");
    else if (field === "documentation") lines.push("documentation text differs");
    else lines.push(`${field}: ${JSON.stringify(a[field])} -> ${JSON.stringify(b[field])}`);
  }
  return lines;
}

const UPDATE_PATHS = [
  "display_name", "user_labels", "documentation", "combiner", "enabled",
  "conditions", "alert_strategy", "notification_channels",
];

/// `channelName` null means the channel is about to be created: the alert
/// will be pointed at it once it exists.
export function planPolicies(policies, channelName, projectName, noise = KNOWN_NOISE) {
  // Compare against the channel that will exist, so a dry run before the
  // channel exists does not report a difference that `apply` will not make.
  const placeholder = "<new email channel>";
  return desiredPolicies(channelName ?? placeholder, noise).map(({key, policy}) => {
    const area = `Alert "${policy.displayName}"`;
    const existing =
      policies.find((p) => p.userLabels?.["setup-ops-key"] === key) ??
      policies.find((p) => p.displayName === policy.displayName);
    if (!existing) {
      return {
        area,
        action: "create",
        details: describePolicy(policy),
        request: {kind: "createAlertPolicy", name: projectName, alertPolicy: policy, needsChannel: channelName === null},
      };
    }
    const differences = policyDifferences(existing, policy);
    if (differences.length === 0) return {area, action: "ok", details: ["as wanted"]};
    return {
      area,
      action: "update",
      details: differences,
      request: {
        kind: "updateAlertPolicy",
        alertPolicy: {...policy, name: existing.name},
        updateMask: {paths: UPDATE_PATHS},
        needsChannel: channelName === null,
      },
    };
  });
}

function describePolicy(policy) {
  const condition = policy.conditions[0];
  const lines = [];
  if (condition.conditionMatchedLog) {
    lines.push("fires on any log entry matching:");
    for (const line of condition.conditionMatchedLog.filter.split("\n")) lines.push(`    ${line}`);
  }
  if (condition.conditionAbsent) {
    lines.push(`fires when this metric has no data for ${seconds(condition.conditionAbsent.duration) / 60} minutes:`);
    lines.push(`    ${condition.conditionAbsent.filter}`);
  }
  const rate = seconds(policy.alertStrategy?.notificationRateLimit?.period);
  if (rate) lines.push(`at most one email every ${rate / 60} minutes`);
  lines.push(`emails: ${policy.notificationChannels.join(", ") || "(none)"}`);
  return lines;
}

/// Reads production through `gateway` and returns the plan. Reads only.
export async function plan(gateway, {project = PROJECT, email}) {
  if (!email || !email.includes("@")) throw new Error("--email <address> is required");
  const projectName = `projects/${project}`;
  const databaseName = `${projectName}/databases/${DATABASE}`;

  const database = await gateway.getDatabase(databaseName);
  const schedules = await gateway.listBackupSchedules(databaseName);
  const channels = await gateway.listNotificationChannels(projectName);
  const policies = await gateway.listAlertPolicies(projectName);

  const channel = planChannel(channels, email, projectName);
  return [
    planDatabase(database, databaseName),
    planBackupSchedule(schedules, databaseName),
    channel.item,
    ...planPolicies(policies, channel.channelName, projectName),
  ];
}

export function describePlan(items, {applying = false} = {}) {
  const marks = {ok: "=", create: "+", update: "~"};
  const lines = [];
  for (const item of items) {
    lines.push(`${marks[item.action]} ${item.area}${item.action === "ok" ? " (no change)" : `: ${item.action}`}`);
    for (const detail of item.details) lines.push(`    ${detail}`);
  }
  const changes = items.filter((item) => item.action !== "ok").length;
  lines.push("");
  if (changes === 0) lines.push("Nothing to change.");
  else if (applying) lines.push(`${changes} change(s) to make.`);
  else lines.push(`${changes} change(s) would be made. Nothing was changed: run again with --apply to make them.`);
  return lines.join("\n");
}

/// Makes the plan's changes, in order. The channel comes before the alerts,
/// which take its name.
export async function apply(gateway, items, log = console.log) {
  let channelName = null;
  for (const item of items) {
    if (item.action === "ok") continue;
    const request = item.request;
    switch (request.kind) {
      case "updateDatabase":
        await gateway.updateDatabase({database: request.database, updateMask: request.updateMask});
        break;
      case "createBackupSchedule":
        await gateway.createBackupSchedule({parent: request.parent, backupSchedule: request.backupSchedule});
        break;
      case "updateBackupSchedule":
        await gateway.updateBackupSchedule({backupSchedule: request.backupSchedule, updateMask: request.updateMask});
        break;
      case "createNotificationChannel": {
        const created = await gateway.createNotificationChannel({name: request.name, notificationChannel: request.notificationChannel});
        channelName = created.name;
        break;
      }
      case "updateNotificationChannel":
        await gateway.updateNotificationChannel({notificationChannel: request.notificationChannel, updateMask: request.updateMask});
        break;
      case "createAlertPolicy":
        await gateway.createAlertPolicy({name: request.name, alertPolicy: withChannel(request, request.alertPolicy, channelName)});
        break;
      case "updateAlertPolicy":
        await gateway.updateAlertPolicy({alertPolicy: withChannel(request, request.alertPolicy, channelName), updateMask: request.updateMask});
        break;
      default:
        throw new Error(`unknown change ${request.kind}`);
    }
    log(`done: ${item.area}`);
  }
}

function withChannel(request, policy, channelName) {
  if (!request.needsChannel) return policy;
  if (!channelName) throw new Error("the email channel was not created, so the alert has nowhere to send");
  return {...policy, notificationChannels: [channelName]};
}

// --- Google -------------------------------------------------------------------

/// The real thing: official Google client libraries, Application Default
/// Credentials. Loaded only here so the tests need no packages.
export async function googleGateway() {
  const {v1} = (await import("@google-cloud/firestore")).default;
  const monitoring = (await import("@google-cloud/monitoring")).default;
  const firestore = new v1.FirestoreAdminClient();
  const channels = new monitoring.NotificationChannelServiceClient();
  const policies = new monitoring.AlertPolicyServiceClient();
  return {
    async getDatabase(name) {
      return (await firestore.getDatabase({name}))[0];
    },
    async updateDatabase(request) {
      const [operation] = await firestore.updateDatabase(request);
      return (await operation.promise())[0];
    },
    async listBackupSchedules(parent) {
      return (await firestore.listBackupSchedules({parent}))[0].backupSchedules ?? [];
    },
    async createBackupSchedule(request) {
      return (await firestore.createBackupSchedule(request))[0];
    },
    async updateBackupSchedule(request) {
      return (await firestore.updateBackupSchedule(request))[0];
    },
    async listNotificationChannels(name) {
      return (await channels.listNotificationChannels({name}))[0];
    },
    async createNotificationChannel(request) {
      return (await channels.createNotificationChannel(request))[0];
    },
    async updateNotificationChannel(request) {
      return (await channels.updateNotificationChannel(request))[0];
    },
    async listAlertPolicies(name) {
      return (await policies.listAlertPolicies({name}))[0];
    },
    async createAlertPolicy(request) {
      return (await policies.createAlertPolicy(request))[0];
    },
    async updateAlertPolicy(request) {
      return (await policies.updateAlertPolicy(request))[0];
    },
  };
}

export function parseArgs(argv) {
  const options = {apply: false, email: null, project: PROJECT};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--apply") options.apply = true;
    else if (arg === "--email") options.email = argv[++i] ?? null;
    else if (arg.startsWith("--email=")) options.email = arg.slice("--email=".length);
    else if (arg === "--project") options.project = argv[++i] ?? PROJECT;
    else if (arg.startsWith("--project=")) options.project = arg.slice("--project=".length);
    else throw new Error(`unknown argument ${arg}`);
  }
  return options;
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  const gateway = await googleGateway();
  console.log(`setup-ops: project ${options.project}, ${options.apply ? "APPLY: production will be changed" : "dry run: reads only"}\n`);
  const items = await plan(gateway, options);
  console.log(describePlan(items, {applying: options.apply}));
  if (!options.apply || items.every((item) => item.action === "ok")) return;

  console.log("");
  await apply(gateway, items);
  // Read everything again: a second pass must find nothing left to do.
  const after = await plan(gateway, options);
  const left = after.filter((item) => item.action !== "ok");
  console.log(left.length === 0 ? "\nChecked again: everything is as wanted." : `\nStill different after applying:\n${describePlan(left)}`);
  if (left.length > 0) process.exitCode = 1;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(`setup-ops failed: ${error.message}`);
    process.exitCode = 1;
  });
}
