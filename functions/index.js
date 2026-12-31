const {
  onCall,
  onRequest,
  HttpsError,
} = require("firebase-functions/v2/https");
const {setGlobalOptions} = require("firebase-functions/v2");
const {onSchedule} = require("firebase-functions/v2/scheduler");
const {
  onDocumentCreated,
  onDocumentDeleted,
  onDocumentWritten,
} = require("firebase-functions/v2/firestore");
const {
  defineSecret,
  defineString,
  defineInt,
  defineBoolean,
} = require("firebase-functions/params");
// firebase-admin 14 removed the namespaced API. The old calls parsed, linted
// and deployed cleanly, then threw on the first real request and reached the
// app as a bare "Internal". Import each service's modular entry point instead.
const {initializeApp} = require("firebase-admin/app");
const {getFirestore} = require("firebase-admin/firestore");
const {getAuth} = require("firebase-admin/auth");
const {getStorage} = require("firebase-admin/storage");
// Heavy modules load on first use. Friend callables share this file with the
// report and recovery ones, and every top-level require is paid by every cold
// start, so only what each handler needs is loaded when it runs.
const lazy = (load) => {
  let mod;
  return () => (mod = mod || load());
};
const vision = lazy(() => require("@google-cloud/vision"));
const anthropicSdk = lazy(() => require("@anthropic-ai/sdk"));
const reportService = lazy(() => require("./report-service"));
const purchases = lazy(() => require("./purchases"));
const drinkLookup = lazy(() => require("./drink-lookup"));
const prompts = lazy(() => require("./prompts"));
const morningPrompt = lazy(() => require("./recovery/prompt"));
const morningPlan = lazy(() => require("./recovery/plan"));
const recoveryImage = lazy(() => require("./recovery/image"));
const {deleteAccount} = require("./accounts");
const {
  validateRequest,
  isProTester,
  assertPromptFits,
  EVERYONE_PAID,
} = require("./report-policy");
const {
  loadMorningContext,
  assertPlannable,
  finalizePlan,
} = require("./recovery/morning");
const liveActivity = require("./live-activity");
const social = require("./social");
const interactions = require("./interactions");
const nightStart = require("./night-start");
const nightEnd = require("./night-end");
const {setAvatar, verdictOf} = require("./avatar");
const nightPhotos = require("./night-photos");
const {clientConfig} = require("./client-config");
const {makeSwitches, readSwitches} = require("./switches");
const {isDigestToken, ownerDigest} = require("./owner-digest");
const {
  requireAdmin,
  listPendingPhotos,
  reviewPhoto,
} = require("./recovery/review");

initializeApp();
setGlobalOptions({region: "us-central1", maxInstances: 10});
// What the owner has turned off from the console, read at most twice a minute
// (docs/remote-switches.md). Every callable that has a switch goes through
// `switches.pausable` and refuses while it is off.
const switches = makeSwitches({read: () => readSwitches(getFirestore())});
const claudeKey = defineSecret("CLAUDE_API_KEY");
const appleKey = defineSecret("APPLE_IAP_PRIVATE_KEY");
const keyId = defineString("APPLE_IAP_KEY_ID");
const issuerId = defineString("APPLE_IAP_ISSUER_ID");
const appAppleId = defineInt("APPLE_APP_ID");
const allowSandbox = defineBoolean("APPLE_ALLOW_SANDBOX", {default: false});
// Uids billed as paid without a verifiable receipt. A TestFlight purchase is
// a sandbox one and cannot be verified while allowSandbox is false, which
// left our own testers on the free tier. Server configuration only.
const proTesters = defineString("PRO_TESTER_UIDS", {default: ""});
// Uids allowed to review recovery photos. Empty denies everyone.
const adminUids = defineString("ADMIN_UIDS", {default: ""});
// SHA-256 of the token the owner's server sends to ownerDigest. Empty denies
// everyone.
const digestTokenSha256 = defineString("DIGEST_TOKEN_SHA256", {default: ""});
// APNs auth key (.p8) for lock-screen pushes. Separate from the App Store
// Connect key above: Apple issues push keys under Certificates, IDs & Profiles.
const apnsKey = defineSecret("APNS_AUTH_KEY");
// Handed to the app by getClientConfig: the repo is public, so it cannot
// ship inside the build.
const tiktokAppSecret = defineSecret("TIKTOK_APP_SECRET");
const apnsKeyId = defineString("APNS_KEY_ID");
const appleTeamId = defineString("APPLE_TEAM_ID", {default: "6T5DB8M42N"});
const liveActivityTopic = defineString("LIVE_ACTIVITY_TOPIC", {
  default: "com.lorenzoog.siptrack.push-type.liveactivity",
});
// New library photos generated per UTC day across the whole app. They are an
// app-wide cost, outside the per-user budget in report-policy.js; past the
// cap a new item is saved without a photo and the plan shows an icon tile.
const photoDailyCap = defineInt("PHOTO_DAILY_CAP", {default: 10});
// Vertex AI image model for new recovery library photos. Confirm the id
// before deploying: it is the newest Gemini image id the installed
// @google/genai lists.
const imageModel = defineString("IMAGE_MODEL", {
  default: "gemini-3.1-flash-image",
});

exports.requestReport = onCall(
    {
      secrets: [claudeKey, appleKey],
      timeoutSeconds: 120,
      enforceAppCheck: true,
    },
    switches.pausable("requestReport", async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      const {
        kind: reportKind,
        id: eventId,
        payload,
      } = validateRequest(request.data);
      // Before any quota is reserved: an oversized prompt is refused, so it
      // must not also cost the caller one of their reports. The guard inside
      // `generate` below is the billing boundary; this one is the fair one.
      // A morning prompt needs the database, so it is checked further down.
      if (reportKind !== "morning") {
        const preview = prompts().buildPrompt(reportKind, payload);
        assertPromptFits(preview.system, preview.prompt);
      }
      const db = getFirestore();
      if ((await db.doc(`account_deletions/${request.auth.uid}`).get()).exists) {
        throw new HttpsError(
            "failed-precondition",
            "Account deletion is in progress.",
        );
      }
      const purchase = await purchases().verifyPurchase(
          request.data.signedTransaction,
          request.auth.uid,
          {
            key: appleKey.value(),
            keyId: keyId.value(),
            issuerId: issuerId.value(),
            appAppleId: appAppleId.value(),
            allowSandbox: allowSandbox.value(),
          },
      );
      // The morning prompt is built once, from the library and this user's
      // last 30 days, and is exactly what `generate` sends, so this one guard
      // is both the fair and the billing one. The schema travels with it and
      // is priced with it.
      let morning = null;
      if (reportKind === "morning") {
        const ctx = await loadMorningContext({
          db,
          uid: request.auth.uid,
          payload,
        });
        const prompt = morningPrompt().buildMorningPrompt(ctx);
        assertPromptFits(
            prompt.system + JSON.stringify(morningPlan().PLAN_JSON_SCHEMA),
            prompt.prompt,
        );
        // Also a certain refusal, so also before any quota is reserved.
        assertPlannable(ctx);
        morning = {ctx, prompt};
      }
      return reportService().generateReport({
        db,
        uid: request.auth.uid,
        data: request.data,
        purchase,
        tester: isProTester(request.auth.uid, proTesters.value()),
        everyonePaid: EVERYONE_PAID,
        generate: async (kind, data) => {
          if (morning) {
            const client = new (anthropicSdk().Anthropic)({
              apiKey: claudeKey.value(),
              timeout: 25000,
              maxRetries: 1,
            });
            const response = await client.messages.create({
              // Same model, thinking and output cap as the reports below,
              // for the same reasons.
              model: "claude-haiku-5-5",
              thinking: {type: "disabled"},
              max_tokens: 700,
              system: morning.prompt.system,
              messages: [{role: "user", content: morning.prompt.prompt}],
              // Structured output holds the reply to the plan's shape.
              // parsePlan still checks every id and length; when it refuses
              // a reply it throws, which is a failed attempt the app retries.
              output_config: {
                format: {
                  type: "json_schema",
                  schema: morningPlan().PLAN_JSON_SCHEMA,
                },
              },
            });
            // A cut-off reply (max_tokens) or a refusal fails parsePlan
            // below; logging why first tells the two apart from a bad plan.
            if (response.stop_reason !== "end_turn") {
              console.warn("morning plan: model stopped early", {
                stopReason: response.stop_reason,
                outputTokens: response.usage?.output_tokens,
              });
            }
            const text = response.content
                .filter((block) => block.type === "text")
                .map((block) => block.text)
                .join("\n");
            return finalizePlan({
              db,
              uid: request.auth.uid,
              eventId,
              parsed: morningPlan().parsePlan(text, morning.ctx),
              ctx: morning.ctx,
              now: Date.now(),
              dailyCap: photoDailyCap.value(),
            });
          }
          const prompt = prompts().buildPrompt(kind, data);
          // What we pay for is this prompt, not the payload it came
          // from; the two sizes are not the same.
          assertPromptFits(prompt.system, prompt.prompt);
          const client = new (anthropicSdk().Anthropic)({
            apiKey: claudeKey.value(),
            timeout: 25000,
            maxRetries: 1,
          });
          const response = await client.messages.create({
            // claude-haiku-5-5 costs $0.10/$0.50 per MTok against Haiku 4.5's
            // $1/$5 — a tenth, for the same short summaries. Thinking is on by
            // default on this model and is billed as output, so it is turned
            // off: these reports are one short pass over a fixed field list,
            // not reasoning work. Keep max_tokens in step with
            // MAX_OUTPUT_TOKENS in report-policy.js, which prices the caps.
            model: "claude-haiku-5-5",
            thinking: {type: "disabled"},
            max_tokens: 700,
            system: prompt.system,
            messages: [{role: "user", content: prompt.prompt}],
          });
          return response.content
              .filter((block) => block.type === "text")
              .map((block) => block.text)
              .join("\n");
        },
      });
    }),
);

exports.lookupDrink = onCall(
    {
      secrets: [claudeKey, appleKey],
      timeoutSeconds: 30,
      enforceAppCheck: true,
    },
    switches.pausable("lookupDrink", async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      const purchase = await purchases().verifyPurchase(
          request.data?.signedTransaction,
          request.auth.uid,
          {
            key: appleKey.value(),
            keyId: keyId.value(),
            issuerId: issuerId.value(),
            appAppleId: appAppleId.value(),
            allowSandbox: allowSandbox.value(),
          },
      );
      return drinkLookup().lookupDrink({
        db: getFirestore(),
        uid: request.auth.uid,
        data: request.data,
        purchase,
        tester: isProTester(request.auth.uid, proTesters.value()),
        everyonePaid: EVERYONE_PAID,
        generate: async (prompt) => {
          const client = new (anthropicSdk().Anthropic)({
            apiKey: claudeKey.value(),
            timeout: 20000,
            maxRetries: 1,
          });
          const response = await client.messages.create({
            // Same model and the same reasons as the report above. Keep
            // max_tokens in step with MAX_OUTPUT_TOKENS in drink-lookup.js.
            model: "claude-haiku-5-5",
            thinking: {type: "disabled"},
            max_tokens: 200,
            system: prompt.system,
            messages: [{role: "user", content: prompt.prompt}],
          });
          return response.content
              .filter((block) => block.type === "text")
              .map((block) => block.text)
              .join("\n");
        },
      });
    }),
);

exports.deleteAccount = onCall(
    {timeoutSeconds: 120, enforceAppCheck: true},
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return deleteAccount({
        db: getFirestore(),
        auth: getAuth(),
        bucket: getStorage().bucket(),
        uid: request.auth.uid,
        authTime: request.auth.token.auth_time,
      });
    },
);

exports.syncLiveActivity = onCall(
    {timeoutSeconds: 30, enforceAppCheck: true},
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return liveActivity.syncLiveActivity({
        db: getFirestore(),
        uid: request.auth.uid,
        data: request.data,
      });
    },
);

// Every 5 minutes, push each live night's current BAC to its lock screen, and
// end the lock-screen activity of a night that ended while its app slept.
exports.pushLiveActivities = onSchedule(
    {schedule: "every 5 minutes", secrets: [apnsKey], timeoutSeconds: 120},
    async () => {
      const nowMs = Date.now();
      const client = liveActivity.apnsClient({
        jwt: liveActivity.apnsJwt({
          key: apnsKey.value(),
          keyId: apnsKeyId.value(),
          teamId: appleTeamId.value(),
          nowSeconds: Math.floor(nowMs / 1000),
        }),
        topic: liveActivityTopic.value(),
      });
      try {
        await liveActivity.pushDue({
          db: getFirestore(),
          nowMs,
          send: client.send,
        });
      } finally {
        client.close();
      }
    },
);

// Friends v1. Each callable is a thin shell: auth check, then social.js (or
// interactions.js for night reactions and comments).
const socialCallable = (fn, handlers = social) => onCall(
    {timeoutSeconds: 30, enforceAppCheck: true},
    switches.pausable(fn, async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return handlers[fn]({
        db: getFirestore(),
        uid: request.auth.uid,
        data: request.data,
      });
    }),
);

// Request and accept pushes go out with an APNs client built per call. A
// bad key or config only loses the push, never the friendship write.
const alertPushClient = () => {
  try {
    return liveActivity.apnsClient({
      jwt: liveActivity.apnsJwt({
        key: apnsKey.value(),
        keyId: apnsKeyId.value(),
        teamId: appleTeamId.value(),
        nowSeconds: Math.floor(Date.now() / 1000),
      }),
      topic: "com.lorenzoog.siptrack",
      pushType: "alert",
    });
  } catch (error) {
    console.error("APNs client setup failed; pushes skipped", error);
    return null;
  }
};

const pushingCallable = (
    fn, handlers = social, notifier = social.notifyFromPushTokens,
) => onCall(
    {secrets: [apnsKey], timeoutSeconds: 30, enforceAppCheck: true},
    switches.pausable(fn, async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      const client = alertPushClient();
      try {
        const db = getFirestore();
        return await handlers[fn]({
          db,
          uid: request.auth.uid,
          data: request.data,
          notify: client ?
            notifier({db, send: client.send}) :
            async () => {},
        });
      } finally {
        if (client) client.close();
      }
    }),
);

exports.claimUsername = socialCallable("claimUsername");
exports.setDisplayName = socialCallable("setDisplayName");
exports.suggestFriends = socialCallable("suggestFriends");
exports.searchUsers = socialCallable("searchUsers");
exports.cancelFriendRequest = socialCallable("cancelFriendRequest");
exports.removeFriend = socialCallable("removeFriend");
exports.blockUser = socialCallable("blockUser");
exports.unblockUser = socialCallable("unblockUser");
exports.reportUser = onCall(
    {timeoutSeconds: 30, enforceAppCheck: true},
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return social.reportUser({
        db: getFirestore(),
        bucket: getStorage().bucket(),
        uid: request.auth.uid,
        data: request.data,
      });
    },
);
exports.registerPushToken = socialCallable("registerPushToken");
exports.unregisterPushToken = socialCallable("unregisterPushToken");
exports.sendFriendRequest = pushingCallable("sendFriendRequest");
exports.respondToFriendRequest = pushingCallable("respondToFriendRequest");

// Night reactions and comments. Reacting and commenting push the owner,
// earlier commenters and mentioned friends, so those two carry the APNs key.
exports.reactToNight = pushingCallable(
    "reactToNight", interactions, interactions.notifyThread);
exports.addComment = pushingCallable(
    "addComment", interactions, interactions.notifyThread);
exports.deleteComment = socialCallable("deleteComment", interactions);
exports.getNightThread = socialCallable("getNightThread", interactions);

// A shared night starting pushes "@x started a night" to the owner's friends.
// Every drink rewrites the doc, so all but the write that brings a new night
// return before an APNs client is built. Incognito nights never write it.
exports.notifyFriendsOfNight = onDocumentWritten(
    {document: "shared_nights/{uid}", secrets: [apnsKey], timeoutSeconds: 120},
    async (event) => {
      const now = Date.now();
      const startedAt = nightStart.isNewNight(
          event.data && event.data.before.data(),
          event.data && event.data.after.data(),
          now,
      );
      if (startedAt === null) return;
      const client = alertPushClient();
      if (!client) return;
      try {
        await nightStart.notifyFriendsOfNight({
          db: getFirestore(),
          uid: event.params.uid,
          startedAt,
          send: client.send,
          now,
        });
      } finally {
        client.close();
      }
    },
);

// Every 15 minutes, end the nights nobody has touched for 7 hours, as the app
// does when it next runs: friends stop seeing the night as live and its lock
// screen is cleared even if that phone never opens the app again.
exports.endIdleNights = onSchedule(
    {schedule: "every 15 minutes", timeoutSeconds: 300},
    async () => {
      await nightEnd.endIdleNights({db: getFirestore()});
    },
);

// Going incognito, deleting the shared night or the account deletes
// shared_nights/{uid}; the thread of the night that doc held goes with it,
// unless that night's unexpired ended copy still shows it (cleanupEndedThread
// takes it when the copy goes). Earlier nights' threads stay on friends'
// feeds through their ended copies. A TTL delete fires
// this too, which is harmless: the rules hide a thread once its night has
// expired, and its own docs would be collected by TTL two days later.
// Retried on failure (both cleanups are idempotent), so a transient Storage
// or Firestore error does not leave an incognito night's photos for days.
exports.cleanupThreads = onDocumentDeleted(
    {document: "shared_nights/{uid}", timeoutSeconds: 120, retry: true},
    (event) => {
      const args = {
        db: getFirestore(),
        uid: event.params.uid,
        night: event.data && event.data.data(),
        // When it was deleted, not when a retry runs: a night hidden before
        // its time is never taken for one that expired.
        now: Date.parse(event.time),
      };
      return Promise.all([
        interactions.deleteThreadOfNight(args),
        nightPhotos.deletePhotosOfDeletedNight({
          ...args, bucket: getStorage().bucket(),
        }),
      ]);
    },
);

// Deleting an ended copy (that night deleted or made incognito, TTL, account
// deletion) takes its thread, unless the main doc still holds that night.
// Retried on failure, like cleanupThreads.
exports.cleanupEndedThread = onDocumentDeleted(
    {
      document: "shared_nights/{uid}/ended/{started}",
      timeoutSeconds: 120,
      retry: true,
    },
    (event) => {
      const args = {
        db: getFirestore(),
        uid: event.params.uid,
        started: event.params.started,
        night: event.data && event.data.data(),
        // When it was deleted, not when a retry runs: a night hidden before
        // its time is never taken for one that expired.
        now: Date.parse(event.time),
      };
      return Promise.all([
        interactions.deleteThreadOfEndedCopy(args),
        nightPhotos.deletePhotosOfDeletedEndedCopy({
          ...args, bucket: getStorage().bucket(),
        }),
      ]);
    },
);

// Daily: delete night photo files whose night is no longer visible, or whose
// post is gone (older than a day, so an upload in flight is safe), and report
// copies older than 30 days. A run works on at most 5,000 files or for
// 400 s; the next one goes on from its cursor (sweeps/night_photos).
exports.sweepNightPhotos = onSchedule(
    {schedule: "every 24 hours", timeoutSeconds: 540},
    () => nightPhotos.sweepNightPhotos({
      db: getFirestore(),
      bucket: getStorage().bucket(),
    }),
);

/**
 * Accounts whose verified sign-in number is one of these (see
 * social.lookupPhoneOwners, which batches and skips a failed batch).
 * @param {string[]} phones E.164 numbers
 * @return {Promise<{uid: string, phone: string}[]>}
 */
function lookupPhoneOwners(phones) {
  return social.lookupPhoneOwners({auth: getAuth(), phones});
}

/**
 * Whether the caller has a verified number now. Reads the live account, not
 * the token, so a removed number stops matching at once.
 * @param {string} uid the caller
 * @return {Promise<boolean>}
 */
async function callerHasPhone(uid) {
  return Boolean((await getAuth().getUser(uid)).phoneNumber);
}

// Contacts are matched by phone number here and dropped: nothing from the list
// is stored or logged. Matched people may get a "@x is on TrackSip" push, so
// this one carries the APNs key like the friend-request callables.
exports.matchContacts = onCall(
    {secrets: [apnsKey], timeoutSeconds: 60, enforceAppCheck: true},
    switches.pausable("matchContacts", async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      const client = alertPushClient();
      try {
        const db = getFirestore();
        return await social.matchContacts({
          db,
          uid: request.auth.uid,
          data: request.data,
          lookupPhones: lookupPhoneOwners,
          hasPhone: callerHasPhone,
          notify: client ?
            social.notifyFromPushTokens({db, send: client.send}) :
            async () => {},
        });
      } finally {
        if (client) client.close();
      }
    }),
);

let visionClient;
// Likelihood strings per category, as the avatar moderation expects.
const safeSearch = async (buffer) => {
  visionClient = visionClient || new (vision().ImageAnnotatorClient)();
  const [result] = await visionClient.safeSearchDetection({
    image: {content: buffer},
  });
  // A per-image failure comes back as result.error, not a throw; verdictOf
  // throws a "bad-image" error for it. setAvatar fails closed on any throw
  // ("unavailable"); a night photo treats it as final.
  return verdictOf(result);
};
// Loads the Vision client and opens its channel ahead of the first photo.
const warmSafeSearch = async () => {
  visionClient = visionClient || new (vision().ImageAnnotatorClient)();
  await visionClient.initialize();
};

exports.setAvatar = onCall(
    {timeoutSeconds: 30, enforceAppCheck: true},
    switches.pausable("setAvatar", async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return setAvatar({
        db: getFirestore(),
        bucket: getStorage().bucket(),
        uid: request.auth.uid,
        data: request.data,
        safeSearch,
      });
    }),
);

// Each request holds ~10 MB (the JSON body, decoded images, Vision payloads),
// so an instance takes 16 at once rather than the default 80. The feed copies
// sharp makes fit in that too: 16 posts' copies made at once peaked ~30 MB
// above the idle process (measured 2026-12-14), so the memory stays.
exports.postNightPhoto = onCall(
    {
      timeoutSeconds: 60, memory: "512MiB", concurrency: 16,
      enforceAppCheck: true,
    },
    switches.pausable("postNightPhoto", async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      // The app sends this when a night camera opens, so the instance is
      // warm by the time the photo comes.
      if (nightPhotos.isWarmUp(request.data)) {
        // The app's own record of its posting steps, when it sends one: read
        // in the logs to follow a post that looked stuck on a phone.
        const trace = nightPhotos.traceOf(request.data);
        if (trace) {
          console.log("POST_TRACE", JSON.stringify({
            uid: request.auth.uid, trace,
          }));
        }
        const answer = await nightPhotos.warmUp({
          db: getFirestore(),
          uid: request.auth.uid,
          warmSafeSearch,
        });
        // The app drops the lines it sent only once it is told they were
        // logged: a server from before this change answers without `traced`,
        // and the lines are sent again.
        return trace ? {...answer, traced: true} : answer;
      }
      return nightPhotos.postNightPhoto({
        db: getFirestore(),
        bucket: getStorage().bucket(),
        uid: request.auth.uid,
        data: request.data,
        safeSearch,
      });
    }),
);

exports.deleteNightPhoto = onCall(
    {timeoutSeconds: 30, enforceAppCheck: true},
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Please sign in.");
      }
      return nightPhotos.deleteNightPhoto({
        db: getFirestore(),
        bucket: getStorage().bucket(),
        uid: request.auth.uid,
        data: request.data,
      });
    },
);

/**
 * Generates and stores one library photo, with the genai client built per run.
 * @param {string} itemId
 * @param {object} [options] `{versioned}`: regeneration writes a new path.
 * @return {Promise<void>}
 */
async function runLibraryPhoto(itemId, {versioned = false} = {}) {
  // Built per run, not at load, so a cold start that never needs it
  // does not pay for it.
  const {GoogleGenAI} = require("@google/genai");
  const genai = new GoogleGenAI({
    vertexai: true,
    project: process.env.GCLOUD_PROJECT,
    // The Gemini 3.x image models answer only on the global endpoint;
    // us-central1 returns 404 "publisher model not found" for them.
    location: "global",
  });
  await recoveryImage().completeLibraryPhoto({
    db: getFirestore(),
    bucket: getStorage().bucket(),
    itemId,
    now: Date.now(),
    versioned,
    generate: (picked) =>
      recoveryImage().generatePhoto(picked, {genai, model: imageModel.value()}),
  });
}

// A new library item needs a photo. The plan that proposed it is filled in by
// the same run, so the plan is returned without waiting for the image.
exports.generateLibraryPhoto = onDocumentCreated(
    {
      document: "recovery_library/{itemId}",
      memory: "1GiB",
      timeoutSeconds: 120,
    },
    async (event) => {
      const item = event.data && event.data.data();
      if (!item || item.photoStatus !== "generating") return;
      await runLibraryPhoto(event.params.itemId);
    },
);

// No account is asked for: the app calls this on first launch, before sign-in.
// App Check is the gate, so it must stay enforced.
exports.getClientConfig = onCall(
    {secrets: [tiktokAppSecret], timeoutSeconds: 10, enforceAppCheck: true},
    async () => clientConfig({tiktokAppSecret: tiktokAppSecret.value()}),
);

exports.listPendingPhotos = onCall(
    {enforceAppCheck: true},
    async (request) => {
      requireAdmin(request.auth, adminUids.value());
      return listPendingPhotos({db: getFirestore()});
    },
);

exports.reviewPhoto = onCall(
    {enforceAppCheck: true, memory: "1GiB", timeoutSeconds: 120},
    async (request) => {
      requireAdmin(request.auth, adminUids.value());
      const {itemId, action} = request.data ?? {};
      return reviewPhoto({
        db: getFirestore(), itemId, action,
        regenerate: (id) => runLibraryPhoto(id, {versioned: true}),
      });
    },
);

// The owner's own server asks for this once an hour (docs/owner-digest.md). It
// is not the app, so there is no App Check: the token is the gate, checked
// before anything is read. One instance is plenty and caps what a flood of
// refused requests can cost.
exports.ownerDigest = onRequest(
    {timeoutSeconds: 120, maxInstances: 1},
    async (request, response) => {
      response.set("Cache-Control", "no-store");
      if (!isDigestToken(
          request.get("authorization"), digestTokenSha256.value())) {
        response.status(401).json({error: "unauthorized"});
        return;
      }
      response.json(await ownerDigest({db: getFirestore(), auth: getAuth()}));
    },
);
