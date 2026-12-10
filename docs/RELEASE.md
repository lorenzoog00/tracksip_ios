# Release steps

## What changed

The app now calls authenticated, App Check protected Firebase functions for AI
reports and account deletion. **Uploading the iOS app alone is insufficient:**
deploy the matching backend and rules before distributing this build.
Older clients' direct report writes will be rejected by the new rules.

### One-time configuration

1. In Apple Developer, enable App Attest for `com.lorenzoog.siptrack` and refresh
   the app provisioning profile. The Release entitlement uses production App Attest.
2. In Firebase App Check, register the iOS app with App Attest and the Apple team
   ID. Debug builds use Firebase's debug provider; register development debug
   tokens only for development. Do not disable enforcement for production.
3. Obtain an **In-App Purchase API key** in App Store Connect. This is not assumed
   to be the same key as the existing GitHub upload key. Set secrets from a secure
   terminal; do not commit private keys:

   ```powershell
   cd functions
   npx firebase login
   npx firebase functions:secrets:set CLAUDE_API_KEY --project YOUR_PROJECT_ID
   npx firebase functions:secrets:set APPLE_IAP_PRIVATE_KEY --project YOUR_PROJECT_ID
   ```

4. Supply the deployment parameters when Firebase prompts, or in an ignored
   `functions/.env.YOUR_PROJECT_ID` file:

   ```dotenv
   APPLE_IAP_KEY_ID=your_iap_key_id
   APPLE_IAP_ISSUER_ID=your_issuer_uuid
   APPLE_APP_ID=your_numeric_app_store_id
   APPLE_ALLOW_SANDBOX=false
   PRO_TESTER_UIDS=
   ```

   Use a staging project with `APPLE_ALLOW_SANDBOX=true` for TestFlight purchase
   testing. Sandbox purchases do not grant paid backend access when false.

   `PRO_TESTER_UIDS` is the way to test paid behaviour on TestFlight against
   *this* project without turning sandbox verification on for everybody. A
   TestFlight subscription is a sandbox purchase, so with `APPLE_ALLOW_SANDBOX`
   false the server cannot verify it and the tester falls to the free tier —
   paid screens unlocked by local StoreKit, five night reports from the
   backend, and a "limit reached" with no visible cause. List the Firebase uids
   (comma or whitespace separated) that should be billed as paid:

   ```dotenv
   PRO_TESTER_UIDS=uid_one,uid_two
   ```

   It grants the paid *quota tier* only. The daily and monthly ceilings still
   apply, so a listed uid cannot cost more than any paying user, and no
   `purchase_owners` entry is written because there is no transaction to bind.
   Matching is on the whole uid, and an empty value grants nothing. Find a uid
   in Firebase Console → Authentication, or in the app's own account screen.
   Leave it empty unless you are actively testing.
   Existing purchases without an app-account token bind to the first verified
   account that submits them; a second account cannot reuse that binding.

5. For the lock-screen BAC to update while the app is asleep, create an **APNs
   key** in Apple Developer → Certificates, IDs & Profiles → Keys (enable Apple
   Push Notifications service, environment "Sandbox & Production"). This is not
   the In-App Purchase key. Store the `.p8` as a secret with `--data-file` (the
   interactive prompt truncates multi-line keys) and add its Key ID to the
   `.env` file:

   ```powershell
   npx firebase functions:secrets:set APNS_AUTH_KEY --data-file C:\path\AuthKey_XXXXXXXXXX.p8 --project YOUR_PROJECT_ID
   ```

   ```dotenv
   APNS_KEY_ID=XXXXXXXXXX
   ```

   `syncLiveActivity` stores each night's projected curve in `live_activities/{uid}`
   and `pushLiveActivities` pushes the current value every 5 minutes, then closes
   the card of a night nobody ended. Without the key the lock screen still works
   but only updates when the app runs.

### Validate and deploy

Normally you don't deploy by hand. A merge to `main` that touches `functions/`,
`firestore.rules`, `firestore.indexes.json`, `storage.rules` or `firebase.json`
starts the **Deploy backend** workflow: it re-runs the backend tests, waits for
your approval on the `production` environment (Actions → the run → Review
deployments → Approve), deploys rules, indexes, Storage and functions, then
smoke-tests that every callable answers. It authenticates as
`github-deployer@device-streaming-8326abff.iam.gserviceaccount.com` through
Workload Identity Federation, so there is no key to rotate; the functions'
non-secret params come from the `FUNCTIONS_ENV` environment secret (a copy of
`functions/.env.device-streaming-8326abff` — update it when that file changes).
To redeploy without a code change, run the workflow from the Actions tab.

The manual path below still works for emergencies:

```powershell
cd functions
npm ci
npm run lint
npm test
# Requires Java 21+; uses demo-siptrack, never production data.
npm run test:emulator
npm audit --omit=dev
npx firebase deploy --only functions,firestore:rules,storage --project YOUR_PROJECT_ID
```

The live project is `device-streaming-8326abff` ("Tracksip" in the Firebase
console). The auto-generated name is not a scratch project: its project number
matches `GCM_SENDER_ID` in the committed `GoogleService-Info.plist`, which is
what the shipped app talks to. CI does not substitute that plist.

Two things that stop a first deploy on Windows:

- **`Error: User code failed to load ... Timeout after 10000`** is the function
  discovery step, not your code. Raise the limit:
  `$env:FUNCTIONS_DISCOVERY_TIMEOUT=120` before deploying.
- **Both secrets are required to deploy *any* function in this codebase**, even
  `--only functions:deleteAccount`, because `requestReport` declares them. Set a
  multi-line key from the file — the interactive prompt truncates it at the first
  newline: `firebase functions:secrets:set APPLE_IAP_PRIVATE_KEY --data-file
  AuthKey_XXXX.p8`. The non-secret params belong in an ignored
  `functions/.env.<project-id>` file.

Delete the retired functions (`generateNightReport`, `generateRecoveryBrief`,
`generateCoachReport`) when deployment prompts. They are replaced by
`requestReport` and `deleteAccount`. Do not leave the old triggers deployed:
legacy pending documents must not trigger unrestricted model requests.
Deploy during a controlled rollout; existing clients cannot use their old report
or client-only deletion flows once the rules change.

There is no client write access to quotas, jobs, purchase ownership, or report
results. The owner can still sync ordinary event/profile/drink/challenge data.
Request metadata is validated; model calls have a timeout and bounded retries.
Failed requests consume quota because a provider may have already incurred cost.
Per report: at most three attempts. Concurrent requests share one claim.
Requests interrupted by a process failure become retryable after 150 seconds.

Free monthly limits: 5 night reports, 5 recovery briefs, 5 weekly reports,
1 monthly report, and 5 comparisons. Pro allows 300 reports total per UTC month;
all accounts have a 30-report UTC daily ceiling. The app discloses the Pro limits.
Quotas are server-owned and cannot be reset through the profile.

Deletion recursively removes all user collections, including recoveries and jobs,
then deletes Firebase Auth. A server-only `account_deletions/{uid}` marker remains
to reject late writes and still-valid old tokens. Purchase-owner mappings are
removed. Do not delete the marker during an in-flight deletion or token lifetime.
If deletion fails, the account remains blocked from writes and deletion can be
retried after signing in. Confirm the retry operationally in staging.

### Xcode / App Store Connect

1. Run the macOS CI workflow, including the entitlement regression test. The
   TestFlight workflow now requires CI success for its own source revision.
2. Open `siptrack.xcodeproj`; select the `siptrack` scheme, generic iOS device,
   then Product > Archive. Archives use Release. Local StoreKit files stay in
   the project for tests and are excluded from app resources.
3. On a real device verify: sign-in with each provider, cancellation and success
   of account deletion, purchases/restore/refund/expiry, ad consent and privacy
   choices, AI opt-in/off, quota errors/retry, Watch, widgets, and Live Activities.
4. Update App Store privacy answers and the hosted privacy policy to cover Firebase,
   Anthropic report processing, Apple purchase verification, and App Check.
   AI processing is disabled until the user enables it in Profile.
5. Validate the archive in Organizer and upload to App Store Connect. No upload or
   production deployment is performed by this cleanup.

## Friends / social release checklist

Friends v1 adds 11 callable functions, new Firestore rules and indexes, avatar
uploads and a report alert. None of this ships with the app build: do every step
below before distributing it. This list predates the **Deploy backend** workflow:
a merge to `main` that touches the backend now deploys rules, indexes, Storage
and functions once you approve it (see "Validate and deploy"), so the
`firebase deploy` commands below are the manual path for emergencies or an
ordered rollout. The console steps are done by the developer with their own
credentials.

1. **Firebase project `device-streaming-8326abff`** (the live one, "Tracksip" in
   the console). In Google Cloud Console for that project, enable the **Cloud
   Vision API** (avatar SafeSearch runs on it).
2. Make sure the **default Storage bucket exists** (Firebase Console → Storage →
   Get started; **choose Production mode**). Avatar uploads fail without it.
   `storage.rules` denies every client read and write; avatars are written by
   the Admin SDK and served through token download URLs, which still work.
3. Deploy rules, indexes, Storage rules and functions together:

   ```powershell
   cd functions
   $env:FUNCTIONS_DISCOVERY_TIMEOUT=120
   npx firebase deploy --only firestore:rules,firestore:indexes,storage,functions --project device-streaming-8326abff
   ```

   `firestore.indexes.json` declares the `blocked.uid` collection-group index and
   the `shared_nights.expires_at` TTL policy. **A missing `blocked.uid` index makes
   `deleteAccount` fail in production**, because deletion queries who blocked the
   user. The TTL policy is what actually deletes expired shared nights.
4. Confirm all 11 new callables exist (the secrets from "One-time
   configuration" above are still required to deploy):

   ```powershell
   npx firebase functions:list --project device-streaming-8326abff
   ```

   Expect `claimUsername`, `searchUsers`, `sendFriendRequest`,
   `respondToFriendRequest`, `cancelFriendRequest`, `removeFriend`, `blockUser`,
   `unblockUser`, `reportUser`, `setAvatar` and `registerPushToken`. A shipped
   callable that is missing from this list is a 404 in the app.
5. **Report alert.** In Google Cloud Console → Logging → Log-based alerts, create
   an alert on log text `SOCIAL_REPORT` (the `reportUser` function logs it) that
   emails the developer. We act on reports within 24 hours, as Apple asks of apps with
   user-generated content.
   Test it by filing a report from a test account.
6. **App Privacy and privacy policy.** In App Store Connect → App Privacy add:
   **Photos or Videos** (the profile photo). The username is a handle, covered by
   the existing **User ID**; drink and BAC data shared with friends stays under
   **Health** (also shared with other users). All linked to the user, not used for
   tracking, purpose App Functionality. State in the privacy policy (https://tracksip.online/policy)
   that drink and BAC data of a night is shared with the user's friends for 24
   hours (unless incognito), that profile photos are checked by Google Cloud
   Vision SafeSearch, and that account deletion removes friendships, requests,
   blocks, avatar and shared nights. `PrivacyInfo.xcprivacy` is already updated.
7. **Two-account TestFlight QA.** Use two real devices or accounts, A and B:
   1. Both claim a username.
   2. A sends B a request; B accepts. A push arrives on both sides.
   3. A starts a night: B sees it live in the feed with a matching BAC.
   4. A turns incognito on mid-night: the night disappears from B's feed.
   5. A turns incognito off, then ends a normal night: it moves to "Last 24
      hours" on B.
   6. B blocks A: search and feed are empty both ways.
   7. Delete account A: B's friends list no longer shows A.
   8. Report a user from the friends list, search results and incoming requests,
      once by username and once by photo; the `SOCIAL_REPORT` email arrives.
8. **Night reactions and comments.** Before shipping a build with reactions,
   comments and mentions, deploy in this order, each step finished before the
   next (from `functions/`, with `$env:FUNCTIONS_DISCOVERY_TIMEOUT=120` as in
   step 3):
   1. **Indexes first, then wait until they are built.**

      ```powershell
      npx firebase deploy --only firestore:indexes --project device-streaming-8326abff
      ```

      This adds the collection-group `uid` indexes on `reactions` and
      `comments` (account deletion queries them; until they are built,
      `deleteAccount` fails) and the TTL policies on `expires_at` of
      `night_threads`, `reactions`, `comments` and `limits`. TTL only collects
      garbage, 48 h after the night expires; who can read a thread is decided
      from the shared night. In Firebase Console → Firestore → Indexes →
      Single field, wait until every new exemption shows **Enabled** (not
      Building), and until `gcloud firestore fields ttls list --project
      device-streaming-8326abff` shows each TTL policy **ACTIVE**. Building can
      take minutes to hours.
   2. **Then the rules.**

      ```powershell
      npx firebase deploy --only firestore:rules --project device-streaming-8326abff
      ```

      Check the `notification_prefs` rules are live: the Social profile's
      Notifications switches save without a "Couldn't save" notice.
   3. **Then the functions.**

      ```powershell
      npx firebase deploy --only functions --project device-streaming-8326abff
      npx firebase functions:list --project device-streaming-8326abff
      ```

      Confirm `reactToNight`, `addComment`, `deleteComment`, `getNightThread`
      and the `cleanupThreads` Firestore trigger are listed (also after an
      approved Deploy backend run). The updated `reportUser` (comment reports) and
      `registerPushToken` (the `threads` push feature) ship in the same deploy;
      until it is live, the new build's comment reports fail.
   4. **Then ship the build.** Thread pushes only go to an app that registered
      the `threads` feature, so older builds get none; on a test device, open
      the new build once (it re-registers its token) before expecting them.
      In two-account QA also report a comment: the `SOCIAL_REPORT` email
      carries the comment's text, author and night.
9. **Ended nights stay 24 h.** A build that writes ended-night copies
   (`shared_nights/{uid}/ended/{started_at}`) needs, in the same order as
   step 8 (from `functions/`, `$env:FUNCTIONS_DISCOVERY_TIMEOUT=120`):
   1. **Indexes.** `npx firebase deploy --only firestore:indexes --project
      device-streaming-8326abff` adds the `ended.expires_at` field override:
      a TTL policy (collection group `ended`) plus the ascending and
      descending collection-scope indexes the feed's `expires_at >` query
      (newest 10, `expires_at` descending) needs. Until
      the index is **Enabled**, friends' ended-copy listeners fail (the
      feed just shows no ended copies); wait for it and for `gcloud
      firestore fields ttls list --project device-streaming-8326abff` to
      show the `ended` policy **ACTIVE**.
   2. **Rules.** `npx firebase deploy --only firestore:rules --project
      device-streaming-8326abff`. Until they are live the new build's
      writes of an ended night fail whole (the copy is batched with the main
      doc), so deploy rules before shipping the build.
   3. **Functions.** `npx firebase deploy --only functions --project
      device-streaming-8326abff`: `loadNight` accepts ended copies,
      `cleanupThreads` deletes only the deleted night's thread (and not while
      its unexpired ended copy still shows it), the new `cleanupEndedThread`
      trigger deletes a night's thread when its ended copy goes (unless the
      main doc still holds that night), account deletion removes `ended`
      copies. Check `functions:list` lists `cleanupEndedThread`.
   4. **Ship the build.** Two-account QA: A ends a night, B reacts and
      comments; A starts a new night. B sees A twice, "Live now" and "Last
      24 hours", and can still react and comment on the ended one. A sees
      both "You" cards. A turns incognito on for the new night: only the
      live card goes; the ended one and its comments stay.
10. **Bug hunt round 1.** Deploy rules and functions before shipping the
    build (from `functions/`, `$env:FUNCTIONS_DISCOVERY_TIMEOUT=120`):
    1. **Rules.** `validNight` now bounds `started_at`, `last_drink_at` and
       `ended_at` (2020-01-01 ... now + 2 days). Order is not checked, so
       builds in the field that write a backdated last drink keep syncing;
       the app clamps it to the start when reading.
    2. **Functions.** `npx firebase deploy --only functions --project
       device-streaming-8326abff`, then check `functions:list` lists the new
       `unregisterPushToken` callable: the build calls it on sign-out, and
       until it exists sign-out still works but leaves the token behind.
       The same deploy makes `reactToNight` set (not toggle) the reaction
       the app sends; every build already sends `null` to remove, so older
       builds keep working. (This deploy also capped email contact matching
       at 500 a call, twice a day. Superseded: matching is by phone now and
       the server refuses emails; see "Phone friends — one-time setup".)
11. **Friend started a night push.** The approved Deploy backend run ships
    the rules and the trigger together, before the build reaches anyone:
    1. **Rules.** `notification_prefs` accepts `friend_nights`. Until it is
       live, the new "Friends starting a night" switch shows "Couldn't save".
    2. **Functions.** Check `functions:list` lists the `notifyFriendsOfNight`
       Firestore trigger (on `shared_nights/{uid}`). The same deploy makes
       `registerPushToken` keep the `nights` push feature. Until then the
       server drops that feature, and friends get no push until their app
       re-registers on its next launch.
    3. **Two-account QA.** On B, open the new build once so it re-registers
       its token. A starts a night, and B gets "@a started a night"; tapping
       it opens A's night. Then check each of these sends nothing to B:
       - A ends that night and starts another within 12 h;
       - A starts an incognito night;
       - B turns off Social profile → Notifications → "Friends starting a
         night".

## Phone friends — one-time setup

Friend finding by phone replaces email contact matching (spec:
`docs/superpowers/specs/2026-11-20-phone-friends-design.md`). Steps 1–6 are
yours, in the consoles; step 7 is the cutover, done by approving the Deploy
backend run. Do them in order, before distributing the build.

1. **Enable phone sign-in.** Firebase console → Authentication → Sign-in method
   → Phone: Enable. Leave the SMS region policy unset (no region restriction;
   see "SMS abuse" below for what that leaves open).
2. **APNs key for phone auth.** Firebase console → Project settings → Cloud
   Messaging → Apple app configuration: upload the APNs auth key (`.p8`) with
   its Key ID and Team ID. Firebase uses it to verify the device silently
   before falling back to a reCAPTCHA page.
3. **Cost alert, scoped to SMS.** SMS is the one new cost that scales with
   sign-ups, and budgets alert but do not stop spending. The budget covers the
   SMS service only, so other spend can't hide an SMS spike or set it off. In
   Google Cloud Billing → Budgets & alerts → Create budget: name "SMS phone
   auth"; Scope → Projects: `device-streaming-8326abff`; Scope → Services:
   **Identity Platform** (the service that carries phone-auth SMS charges);
   $20 per month; email alerts at 50%, 90% and 100%. Or from a terminal with
   billing permissions:

   ```powershell
   gcloud billing budgets create --billing-account=<BILLING_ACCOUNT_ID> --display-name="SMS phone auth" --budget-amount=20USD --filter-projects=projects/device-streaming-8326abff --filter-services=services/<SERVICE_ID> --threshold-rule=percent=0.5 --threshold-rule=percent=0.9 --threshold-rule=percent=1.0
   ```

   Find the billing account id with
   `gcloud billing projects describe device-streaming-8326abff` (the
   `billingAccountName` field reads `billingAccounts/XXXXXX-XXXXXX-XXXXXX`;
   use the part after the slash). gcloud has no command that lists billing
   services, so find `<SERVICE_ID>` in the Cloud Billing Catalog API (the
   `name` field reads `services/XXXX-XXXX-XXXX`; use the part after the
   slash):

   ```powershell
   $token = gcloud auth print-access-token
   (Invoke-RestMethod -Headers @{Authorization = "Bearer $token"} "https://cloudbilling.googleapis.com/v1/services?pageSize=5000").services | Where-Object displayName -like "*Identity Platform*" | Select-Object name, displayName
   ```

   If nothing prints, the list is paged: re-run with
   `&pageToken=<nextPageToken>` from the previous response.

   The console's Services picker takes the name, so it needs no id. After the
   first days of real SMS, open Billing → Reports filtered to the project: if
   the SMS charges show under another service, scope the budget to that one.
4. **App Store Connect privacy.** App Privacy → add **Phone Number**, linked to
   the user, not used for tracking, purpose App Functionality. Contacts stays
   "not collected": numbers are checked and never stored.
5. **Privacy policy.** Update https://tracksip.online/policy (EMporium web
   repo): the phone number is collected for friend finding; contacts' numbers
   are checked over HTTPS and not stored.
6. **Test number for App Review.** If there isn't one yet, add it in Firebase
   console → Authentication → Sign-in method → Phone → Phone numbers for
   testing (a number with a fixed six-digit code; no SMS goes out). Put the
   Firebase test phone number and its code in App Store Connect → App Review
   Information → Notes (never in this repo).
7. **Cutover: approve the Deploy backend run when the app build is ready.**
   Merging this branch's PR into `main` touches `functions/`, so it queues the
   **Deploy backend** workflow, which waits for your approval on the
   `production` environment (see "Validate and deploy"). Approving it is the
   cutover: once the new functions are live, email matching ends for every
   installed build, with no transition period, and builds already in the field
   get "Update TrackSip to find friends from your contacts." So approve only
   when the app build is ready to submit (archived, privacy labels and policy
   from steps 4 and 5 done), then submit it right after. Check the callables
   once the run is green:

   ```powershell
   npx firebase functions:list --project device-streaming-8326abff
   ```

   A manual `firebase deploy` (the commands under "Validate and deploy") is for
   emergencies only, such as the workflow being broken while a fix must ship.

**SMS abuse (owner note).** All countries stay open: that decision stands. Be
clear about what guards it, though. App Check is enforced on our functions, but
`verifyPhoneNumber` calls Identity Toolkit directly, so App Check on our
functions does not stand between an attacker and sending SMS. The only built-in
guard is Firebase's own device check: a silent APNs push, falling back to
reCAPTCHA. If SMS abuse shows up (the budget alert from step 3, or SMS counts in
Authentication → Usage you can't explain), the options are, without an app
update:

- (a) **App Check enforcement for Firebase Authentication** (Firebase console →
  App Check → APIs → Authentication). Watch its metrics first, the share of
  verified requests, so turning it on doesn't lock out real users on builds
  or devices that don't send a token.
- (b) **An SMS region policy** allowlisting the countries real users come from
  (Firebase console → Authentication → Settings → SMS region policy).
- (c) **The SMS-scoped budget** from step 3, which is the alarm, not a stop.

## Dependencies

Apple's official server library is required to verify the certificate chain,
bundle/environment, and current purchase status with Apple. Firebase App Check
comes from the existing Firebase Swift package. The JavaScript rules-testing and
Firebase CLI packages are development-only. Unused `firebase-functions-test` was
removed. The `gaxios` UUID override keeps its existing v4 usage on a patched,
CommonJS-compatible UUID release; emulator and production dependency checks pass.

## References

- [Apple purchase verification library](https://github.com/apple/app-store-server-library-node)
- [Firebase App Attest setup](https://firebase.google.com/docs/app-check/ios/app-attest-provider)
- [Firebase callable protocol](https://firebase.google.com/docs/functions/callable-reference)
- [Google consent and privacy options](https://developers.google.com/admob/ios/privacy)
- [Apple privacy data identifiers](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatype)
- [NIAAA guidance on alcohol and driving](https://www.niaaa.nih.gov/publications/brochures-and-fact-sheets/truth-about-holiday-spirits)
