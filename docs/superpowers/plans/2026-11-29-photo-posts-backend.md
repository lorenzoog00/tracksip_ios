# Photo posts backend Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Friends-only, moderated, night-scoped photo posts on the backend: rules, post/delete callables, per-photo reactions and comments, cleanup, reports, account deletion.

**Architecture:** Posts live at `night_photos/{uid}/nights/{startedAt}/photos/{photoId}`, written only by Cloud Functions; visibility to friends is decided by the night itself (same check `night_threads` uses), so posts expire with their night. Files go to Storage through the Admin SDK with token URLs, after SafeSearch, exactly like `setAvatar`. Photo threads reuse `interactions.js` with key `{owner}_{startedAt}_{photoId}`.

**Tech Stack:** Firebase Functions v2 (Node 24), firebase-admin, @google-cloud/vision, Firestore rules, node:test, @firebase/rules-unit-testing (Firestore emulator).

**Spec:** `docs/superpowers/specs/2026-11-29-social-first-photo-posts-design.md` (sections 6, 7, 8)

## Global Constraints

- Work in `functions/`, `firestore.rules`, `firestore.indexes.json`, `docs/APP-REVIEW-NOTES.md`. Storage rules stay deny-all (`storage.rules` untouched).
- Every callable: `enforceAppCheck: true`, `request.auth` required ("Please sign in.").
- No new `define*` params (each would need a dotenv value). Constants live in code.
- Photo ids are Firestore auto ids (`[A-Za-z0-9]{20}`), validated with `isValidId` from `social.js`. Uids contain no `_`, so `{owner}_{startedAt}_{photoId}` splits unambiguously.
- Error copy (English, shown in the app): "Start a night to post." · "That photo can't be posted." · "That photo is too large." · "This photo is no longer available." · "That's the photo limit for this night." · "Slow down a little." · "This photo was deleted." (added by the follow-up review: out-of-range; "Pick a username first." and "This account is being deleted." are permission-denied for postNightPhoto)
- Limits: main JPEG ≤ 1,500,000 bytes, inset JPEG ≤ 512 KiB; ≤ 50 posts per night; ≥ 5 s between posts; `drinkNumber` integer 0…999; `bac` number 0…0.6; `drinkName` ≤ 60 chars; `drinkIcon` ≤ 40 chars; `takenAt` within [startedAt − 60 s, now + 5 min].
- Lint must pass (`npm run lint`, eslint-config-google: JSDoc on every function, double quotes, 2-space indent, max-len 80).
- Commit messages: one line, no body (a hook rejects multi-line messages).
- CI runs `npm run lint && npm test && npm run test:emulator` in `functions/`. Run the same locally before each commit; the emulator suite needs Java, which this machine lacks, so emulator tests are verified in CI on the PR.

## Review Focus

- A friend lists a night's photos while the main shared doc has moved on to a newer night but the ended copy is alive → photos still readable (test in Task 1).
- The night turns incognito (main doc deleted, no ended copy) → photos unreadable at once and later deleted by the trigger (Tasks 1 and 4).
- A post arrives before the app has written the shared night (race at night start) → `failed-precondition`, nothing stored, so the app's queue can retry (Task 2).
- SafeSearch passes the main photo but rejects the inset → nothing stored at all (Task 2).
- A reaction or comment on a photo deleted a second ago → `not-found` "This photo is no longer available.", no thread doc created (Task 3).

---

### Task 1: Rules for photo posts and photo threads

**Files:**
- Modify: `firestore.rules` (new `match /night_photos/...` block next to `shared_nights`; extend `match /night_threads/{key}`)
- Modify: `firestore.indexes.json` (TTL overrides)
- Test: `functions/integration/emulator.test.js`

**Interfaces:**
- Produces: readable path `night_photos/{uid}/nights/{started}/photos/{photoId}` (get and list) for the owner, and for friends while the night is visible; no client writes anywhere under `night_photos`. Photo thread summary `night_threads/{uid}_{started}_{photoId}` readable under the existing thread rules plus "photo exists".

- [ ] **Step 1: Write the failing emulator tests** (seed with the admin `db`, read with `env.authenticatedContext(...)`; reuse the shared-night helpers the file already has)

```js
test("photo posts: owner and friends read while the night is visible", ...)
// alice owns a live shared night (started_at S, expires in the future), bob is her friend.
// assertSucceeds(getDoc(photo S/p1)) for alice and bob;
// assertSucceeds(getDocs(collection(night_photos/alice/nights/S/photos))) for bob.
test("photo posts: an ended copy keeps the night's photos visible", ...)
// main doc now holds a newer night T; ended/S exists, unexpired → bob reads S photos.
test("photo posts: hidden once the night is gone or expired", ...)
// no main doc and no ended copy → assertFails for bob (get and list);
// main doc with expires_at in the past → assertFails; alice (owner) still succeeds.
test("photo posts: strangers, anon, tombstoned owners and every client write fail", ...)
// carol (not a friend), unauthenticated, and bob after account_deletions/alice exists → assertFails;
// setDoc/updateDoc/deleteDoc by alice or bob → assertFails.
test("photo threads: summary readable only while the photo exists", ...)
// night_threads/alice_S_p1 exists; bob succeeds while photos/p1 exists, fails after it is deleted;
// two-part night key alice_S keeps working as before.
```

- [ ] **Step 2: Run** `cd functions && npm run test:emulator` (CI, Java missing locally) — Expected: the five new tests FAIL (permission denied), all existing tests pass.

- [ ] **Step 3: Add the rules**

`match /night_photos/{uid}/nights/{started}/photos/{photoId}` with `allow read: if owner(uid) || friendMayRead()` where `friendMayRead()` = signed in, no `account_deletions/{uid}`, `friendships/{uid}/friends/{request.auth.uid}` exists, and the night is visible: main `shared_nights/{uid}` exists with `string(started_at) == started` and `expires_at > request.time`, or `shared_nights/{uid}/ended/{started}` exists with `expires_at > request.time`. Use only path variables (no `resource.data`) so plain list queries pass. No `allow write`. In `night_threads/{key}`, require for three-part keys that `night_photos/{threadOwner()}/nights/{split[1]}/photos/{split[2]}` exists (`key.split('_').size() == 2 || exists(...)`), on both the summary `get` and `reactions/{uid}` `get`. Comment the block in the file's existing style.

- [ ] **Step 4: TTL overrides** in `firestore.indexes.json`: `{"collectionGroup": "photos", "fieldPath": "expires_at", "ttl": true, "indexes": []}` and the same for `"nights"`.

- [ ] **Step 5: Run** lint + unit tests locally; push and confirm the emulator job passes in CI before moving on (or run it in CI with the next task's push).

- [ ] **Step 6: Commit** `git commit -m "Let friends read a night's photo posts while the night is visible, and gate photo threads on the photo"`

### Task 2: `postNightPhoto` and `deleteNightPhoto`

**Files:**
- Create: `functions/night-photos.js`
- Create: `functions/night-photos.test.js`
- Modify: `functions/avatar.js` (export `decodeJpeg(value, maxBytes = MAX_BYTES)` and `isRejected`)
- Modify: `functions/index.js` (wire the two callables)

**Interfaces:**
- Consumes: `decodeJpeg`, `isRejected`, `avatarUrl` from `avatar.js`; `assertNotDeleting`, `isValidId` from `social.js`; the `safeSearch` function already defined in `index.js`.
- Produces:
  - `postNightPhoto({db, bucket, uid, data, safeSearch, now = Date.now()}) → Promise<PostDTO>` where `data = {startedAt: number, takenAt: number, mainJpegBase64: string, insetJpegBase64?: string, drinkName?: string, drinkIcon?: string, drinkNumber: number, bac?: number}` and `PostDTO = {id, started_at, taken_at, main_url, inset_url|null, drink_name|null, drink_icon|null, drink_number, bac|null}`.
  - `deleteNightPhoto({db, bucket, uid, data: {startedAt, photoId}}) → Promise<{status: "deleted"}>` (idempotent).
  - Firestore doc fields: `taken_at` (ms), `main_url`, `inset_url?`, `drink_name?`, `drink_icon?`, `drink_number`, `bac?`, `expires_at` (Timestamp = night `expires_at` + 48 h, TTL only).
  - Counter doc `night_photos/{uid}/nights/{startedAt}`: `{count, last_at, expires_at}` (server-only).
  - Storage: `night_photos/{uid}/{startedAt}/{photoId}_main.jpg`, `..._inset.jpg`, `metadata.metadata.firebaseStorageDownloadTokens` set as in `setAvatar`.
  - Callables `exports.postNightPhoto` (`timeoutSeconds: 60`, `memory: "512MiB"`) and `exports.deleteNightPhoto` (30 s).

- [ ] **Step 1: Write failing unit tests** in `night-photos.test.js` with recording fakes in the style of `avatar.test.js` (fake db with `doc`, `collection().doc()`, `runTransaction`; fake bucket with `file().save/delete`):

```js
test("posts both photos with token URLs and returns the post", ...)
// live night S for uid, clean SafeSearch → two saves at night_photos/u/S/<id>_main.jpg and _inset.jpg,
// doc written with drink_number 3, bac 0.061, drink_name "Margarita"; result.main_url contains "token=".
test("no inset and no bac are stored as absent and returned as null", ...)
test("refuses when the night isn't the caller's live shared night", ...)
// missing main doc, different started_at, ended_at set, expired → HttpsError code "failed-precondition",
// message "Start a night to post.", zero saves.
test("a rejected main or inset stores nothing", ...)
// isRejected verdict on either image → code "invalid-argument", "That photo can't be posted.", zero saves.
test("a SafeSearch outage fails closed", ...)  // safeSearch throws → code "unavailable", zero saves.
test("validates sizes, numbers and times", ...)
// main > 1,500,000 bytes → "That photo is too large."; drinkNumber 1000, -1, 2.5 → invalid-argument;
// bac 0.7 → invalid-argument; takenAt before startedAt − 60 s or after now + 5 min → invalid-argument.
test("enforces 50 posts per night and 5 s between posts", ...)
// counter {count: 50} → "That's the photo limit for this night."; last_at = now − 4000 → "Slow down a little."
test("refuses a deleting account and a caller with no username", ...)
test("delete removes the doc, both files and the photo thread, and is idempotent", ...)
```

- [ ] **Step 2: Run** `cd functions && npm test` — Expected: FAIL (module not found).

- [ ] **Step 3: Implement** `night-photos.js`. Order inside `postNightPhoto`: validate input → `account_deletions` + `public_profiles` checks → live-night check on `shared_nights/{uid}` (`started_at === startedAt`, no `ended_at`, `expires_at > now`) → decode both JPEGs → SafeSearch both (fail closed) → transaction on the counter doc (limit, gap, increment) → save files → write the post doc → return the DTO. `deleteNightPhoto` deletes the doc, both files (`ignoreNotFound: true`) and `recursiveDelete(night_threads/{uid}_{startedAt}_{photoId})`; it does not decrement the counter.

- [ ] **Step 4: Wire** both in `index.js` beside `setAvatar`, passing `getStorage().bucket()` and the existing `safeSearch`.

- [ ] **Step 5: Run** `npm run lint && npm test` — Expected: PASS.

- [ ] **Step 6: Commit** `git commit -m "Add postNightPhoto and deleteNightPhoto, moderated with SafeSearch and scoped to the live shared night"`

### Task 3: Reactions and comments per photo

**Files:**
- Modify: `functions/interactions.js`
- Modify: `functions/social.js` (`PUSH_FEATURES` gains `"photos"`)
- Test: `functions/integration/emulator.test.js` (the file where the night-thread callables are already tested)

**Interfaces:**
- Consumes: Task 2's doc path for the existence check.
- Produces: `reactToNight`, `addComment`, `deleteComment`, `getNightThread` accept optional `data.photoId`. `threadKey(owner, startedAt, photoId)` exported (two-part key when `photoId` is absent). Photo thread docs carry `photo_id`. Push payload gains `photo_id`; `thread-id` uses `threadKey`. New copy, used when `photoId` is set:
  - reaction: `@{from} reacted {emoji} to your photo` / `@{from} and {N} other(s) reacted to your photo`
  - comment: `@{from} commented on your photo: {text}`
  - reply: `@{from} replied on their photo: {text}` / `@{from} on @{ownerName}'s photo: {text}`
  - mention: `@{from} mentioned you on @{ownerName}'s photo: {text}`
  - Photo-thread pushes go only to tokens whose `features` include `"photos"`; night pushes keep requiring `"threads"`.

- [ ] **Step 1: Write failing emulator tests**

```js
test("photo threads: react, comment and read a friend's photo", ...)
// thread doc id "alice_S_p1" with photo_id "p1"; getNightThread({photoId: "p1"}) returns the comment;
// the night's own thread "alice_S" is untouched.
test("photo threads: a deleted photo can't be reacted to or commented on", ...)
// HttpsError code "not-found", message "This photo is no longer available.", no thread doc.
test("photo threads: an invalid photoId is rejected", ...)  // "p_1", "", 42 → invalid-argument
test("photo thread pushes use photo copy and need the photos feature", ...)
// fake send records body "@bob reacted 🔥 to your photo" and thread-id "alice_S_p1";
// a token with features ["threads"] only gets no photo push.
```

- [ ] **Step 2: Run** the emulator suite in CI — Expected: new tests FAIL.

- [ ] **Step 3: Implement**: extend `nightRef` to return `photoId` (null when absent, else must pass `isValidId`); after `loadNight`, require the photo doc when `photoId` is set; build refs with `threadKey`; store `photo_id`; pass `photoId` into push payloads; branch `THREAD_COPY` on `payload.photoId`; gate on the `"photos"` feature in `notifyThread`.

- [ ] **Step 4: Run** `npm run lint && npm test`; CI emulator — Expected: PASS.

- [ ] **Step 5: Commit** `git commit -m "Let friends react to and comment on each photo, reusing night threads keyed by photo"`

### Task 4: Cleanup: deleted nights, account deletion, orphan sweep

**Files:**
- Modify: `functions/night-photos.js`
- Modify: `functions/index.js` (`cleanupThreads`, `cleanupEndedThread`, new `sweepNightPhotos`)
- Modify: `functions/accounts.js` (`deleteSocialData`)
- Test: `functions/night-photos.test.js`, `functions/integration/emulator.test.js` (account deletion test)

**Interfaces:**
- Produces:
  - `deletePhotosOfNight({db, bucket, uid, startedAt}) → Promise<void>`: `recursiveDelete(night_photos/{uid}/nights/{startedAt})`, `bucket.deleteFiles({prefix: "night_photos/{uid}/{startedAt}/"})`, and `recursiveDelete` of every `night_threads` doc with `owner == uid`, `started_at == startedAt` and a `photo_id`.
  - `deletePhotosOfDeletedNight({db, bucket, uid, night, now})` and `deletePhotosOfDeletedEndedCopy({db, bucket, uid, started})`: same "is the night really gone" conditions as `deleteThreadOfNight` / `deleteThreadOfEndedCopy`, then `deletePhotosOfNight`.
  - `deleteAllPhotos({db, bucket, uid})`: `recursiveDelete(night_photos/{uid})` + `deleteFiles({prefix: "night_photos/{uid}/"})`.
  - `sweepNightPhotos({db, bucket, now})`: deletes `night_photos/` files older than 24 h whose post doc is gone, and `reports/photos/` files older than 30 days.
  - `exports.sweepNightPhotos = onSchedule("every 24 hours", ...)`.

- [ ] **Step 1: Write failing tests**

```js
test("a deleted live night takes its photos, files and photo threads", ...)
test("a deleted main doc keeps photos while the ended copy is alive", ...)
test("a deleted ended copy keeps photos while the main doc holds that night", ...)
test("sweep deletes orphaned files after a day and report copies after 30 days", ...)
// fake bucket.getFiles returns metadata.timeCreated; files with a live doc are kept.
// emulator: extend "deleting an account removes every social trace of it" with a post and its counter doc.
```

- [ ] **Step 2: Run** — Expected: FAIL.

- [ ] **Step 3: Implement** the four functions; make both shared-night delete triggers run thread cleanup and photo cleanup (`Promise.all`); call `deleteAllPhotos` from `deleteSocialData` next to the avatar delete; add the scheduled sweep.

- [ ] **Step 4: Run** `npm run lint && npm test`; CI emulator — Expected: PASS.

- [ ] **Step 5: Commit** `git commit -m "Delete a night's photos with the night and the account, and sweep orphaned files daily"`

### Task 5: Reporting a photo

**Files:**
- Modify: `functions/social.js` (`REPORT_KINDS` gains `"post"`; `reportUser` takes `bucket`)
- Modify: `functions/night-photos.js` (`reportedPost`)
- Modify: `functions/index.js` (`reportUser` gets its own `onCall` that passes `bucket`)
- Modify: `docs/APP-REVIEW-NOTES.md` (friends section: photo posts, SafeSearch on both images, reports keep a copy 30 days, incognito)
- Test: `functions/night-photos.test.js`, `functions/integration/emulator.test.js`

**Interfaces:**
- Produces: `reportUser({db, bucket, uid, data})` with `data = {targetUid, kind: "post", startedAt, photoId}`; `reportedPost({db, bucket, uid, targetUid, data}) → {started_at, photo_id, taken_at, drink_name, drink_number, bac, main_copy, inset_copy}` that checks the caller may see the photo (friend, not blocked, night visible — reuse `loadNight`), copies the files to `reports/photos/{reportDocId}/main.jpg` and `inset.jpg`, and returns the stored fields. The `reports` doc gets `post: {...}`.

- [ ] **Step 1: Write failing tests**

```js
test("reporting a post stores a copy of its files and fields", ...)
// copy() calls to reports/photos/<id>/main.jpg; reports doc has kind "post" and post.photo_id "p1".
test("a post report needs a visible photo the reporter may see", ...)
// gone photo → not-found "This photo is no longer available."; non-friend → permission-denied.
```

- [ ] **Step 2: Run** — Expected: FAIL.

- [ ] **Step 3: Implement**, keeping `"photo"` (avatar) and `"comment"` behaviour unchanged.

- [ ] **Step 4: Run** `npm run lint && npm test`; CI emulator — Expected: PASS.

- [ ] **Step 5: Commit** `git commit -m "Report a photo post with a 30-day copy for review, and document photo posts for App Review"`

### Task 6: Profile keys for the photo settings

**Files:**
- Modify: `firestore.rules` (`match /profiles/{id}` under `users/{uid}`: `validProfile` and both `hasOnly` lists)
- Test: `functions/integration/emulator.test.js` (the "every shape the iOS client pushes is accepted" and "wrong types and unknown fields are rejected" tests)

**Interfaces:**
- Produces: profile keys `show_bac_on_photos` (bool, default true) and `photo_posts_notice_seen` (bool, default false), accepted on create and update. The app (photos PR) writes each only when it differs from its default.

- [ ] **Step 1: Write failing emulator assertions**: a profile with `show_bac_on_photos: false, photo_posts_notice_seen: true` is accepted on create and update; `show_bac_on_photos: "no"` is rejected.
- [ ] **Step 2: Run** in CI — Expected: FAIL.
- [ ] **Step 3: Implement**: `d.get('show_bac_on_photos', true) is bool && d.get('photo_posts_notice_seen', false) is bool`, and add both keys to both `hasOnly` lists.
- [ ] **Step 4: Run** lint + unit locally; CI emulator — Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Accept the photo settings in the synced profile"`
