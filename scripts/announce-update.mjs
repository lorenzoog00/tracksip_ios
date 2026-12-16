// Sends one "app news" push to everyone who turned App news on.
//
//   node scripts/announce-update.mjs --title "..." --body "..."          preview only
//   node scripts/announce-update.mjs --title "..." --body "..." --send   really send
//
// Needs gcloud signed in (application default and user), `npm ci` in functions/, and
// APNS_KEY_ID in the environment or in functions/.env.<project>.

import {execSync} from "node:child_process";
import {existsSync, readFileSync} from "node:fs";
import {createRequire} from "node:module";
import {pathToFileURL, fileURLToPath} from "node:url";

const PROJECT = "device-streaming-8326abff";
const TOPIC = "com.lorenzoog.siptrack";
const TEAM_ID = "6T5DB8M42N";

// Opted in means app_news is exactly true: no document or no key is a no.
export function recipients(tokens, prefs) {
  const optedIn = new Set(
      prefs.filter((p) => p.app_news === true).map((p) => p.id));
  return tokens.filter((t) => optedIn.has(t.id) && t.token);
}

export function parseArgs(argv) {
  const value = (name) => {
    const i = argv.indexOf(name);
    return i >= 0 ? (argv[i + 1] || "").trim() : "";
  };
  const title = value("--title");
  const body = value("--body");
  if (!title || !body) throw new Error("--title and --body are required");
  return {title, body, send: argv.includes("--send")};
}

// The route makes a tap open the App Store (PushRoute in the app).
export function pushPayload({title, body}) {
  return {aps: {alert: {title, body}, sound: "default"}, route: "update"};
}

const gcloud = (args) => {
  const local = `${process.env.LOCALAPPDATA}\\Google\\Cloud SDK\\` +
    "google-cloud-sdk\\bin\\gcloud.cmd";
  const bin = existsSync(local) ? `"${local}"` : "gcloud";
  return execSync(`${bin} ${args}`, {encoding: "utf8"}).trim();
};

async function readCollection(name, token) {
  const base = "https://firestore.googleapis.com/v1/projects/" +
    `${PROJECT}/databases/(default)/documents/${name}`;
  const docs = [];
  let page = "";
  do {
    const res = await fetch(`${base}?pageSize=300&pageToken=${page}`, {
      headers: {
        "Authorization": `Bearer ${token}`,
        "x-goog-user-project": PROJECT,
      },
    });
    const json = await res.json();
    if (json.error) throw new Error(`${name}: ${json.error.message}`);
    for (const doc of json.documents || []) {
      const fields = Object.entries(doc.fields || {}).map(
          ([key, v]) => [key, v.stringValue ?? v.booleanValue]);
      docs.push({id: doc.name.split("/").pop(), ...Object.fromEntries(fields)});
    }
    page = json.nextPageToken || "";
  } while (page);
  return docs;
}

function apnsKeyId() {
  if (process.env.APNS_KEY_ID) return process.env.APNS_KEY_ID;
  const file = fileURLToPath(
      new URL(`../functions/.env.${PROJECT}`, import.meta.url));
  const match = existsSync(file) &&
    readFileSync(file, "utf8").match(/^APNS_KEY_ID=(.+)$/m);
  if (!match) throw new Error("Set APNS_KEY_ID");
  return match[1].trim().replace(/^"|"$/g, "");
}

async function main() {
  const {title, body, send} = parseArgs(process.argv.slice(2));
  const access = gcloud("auth application-default print-access-token");
  const tokens = await readCollection("push_tokens", access);
  const prefs = await readCollection("notification_prefs", access);
  const to = recipients(tokens, prefs);
  console.log(`Title: ${title}\nBody:  ${body}`);
  console.log(`Recipients: ${to.length} of ${tokens.length} phones with push`);
  if (!send) {
    console.log("Preview only. Add --send to send it.");
    return;
  }
  const require = createRequire(import.meta.url);
  const apns = require("../functions/live-activity.js");
  const client = apns.apnsClient({
    jwt: apns.apnsJwt({
      key: gcloud("secrets versions access latest " +
        `--secret=APNS_AUTH_KEY --project=${PROJECT}`),
      keyId: apnsKeyId(),
      teamId: TEAM_ID,
      nowSeconds: Math.floor(Date.now() / 1000),
    }),
    topic: TOPIC,
    pushType: "alert",
  });
  const payload = pushPayload({title, body});
  const results = {};
  try {
    for (const t of to) {
      const r = await client.send(t.environment, t.token, payload);
      const key = r.status === 200 ? "sent" : `${r.status} ${r.reason}`;
      results[key] = (results[key] || 0) + 1;
    }
  } finally {
    client.close();
  }
  console.log(results);
}

if (import.meta.url === pathToFileURL(process.argv[1] || "").href) {
  main().catch((error) => {
    console.error(error.message);
    process.exit(1);
  });
}
