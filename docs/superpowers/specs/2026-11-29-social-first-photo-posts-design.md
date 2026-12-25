# Social-first Tracksip: photo posts — design

Date: 2026-11-29 · Status: approved by the owner to start building ("dale … empieza tu").
Section 8 holds calls Claude made after the builder review, for the owner to check.
Amended 2026-11-30: the owner removed the hub's night card and the photo invitation (see
"Owner change, 2026-11-30"; it replaces decisions 6 and 7, section 2's "Your card" and section 4).

## Intent

Tracksip becomes a social app for nights out, in the spirit of BeReal. The Social hub
becomes the screen the app opens on. During a night, every photo you take is posted to
your friends at once — no caption, no editing — stamped with how your night is going:
the drink you just added, which number drink it is, and your BAC. Adding a drink from
the hub always invites you to take that photo. With no night running, the hub tells you
to start one in order to post. Today's Home becomes a secondary screen.

Why: the owner is pivoting the product to a social network. Posting must take one tap,
and getting people to post when they add a drink is the core loop ("es crucial incitar
a que suban fotos cuando agreguen drink").

## Decisions the owner made

| # | Decision |
|---|----------|
| 1 | The app opens on the Social hub; today's Home becomes secondary. |
| 2 | Every photo is its own post. No caption, nothing to fill in: take the photo and it posts. |
| 3 | The photo shows the last drink, its number in the night, and the BAC in its stage colour, as the app shows BAC today. |
| 4 | Photos are posted unless the night is incognito. |
| 5 | Each post shows whether the poster's night is still live, or how long ago the photo was taken. |
| 6 | ~~Adding a drink from the hub always shows the photo invitation — at any BAC, and in driving mode too.~~ Superseded 2026-11-30: the hub has no + Drink and no invitation. |
| 7 | ~~With a night running, the hub's top card becomes a big camera button.~~ Superseded 2026-11-30: one floating camera button during a night, "Start a night to post" without one. |
| 8 | The BAC on the photo never comes with the stage word ("Drunk", "Very Drunk"). |
| 9 | A profile switch, "Show BAC on my photos", on by default. |
| 10 | No rankings or comparisons between friends: you see your friends and their photos. No BeReal-style "post to see your friends" lock. |
| 11 | The night story video keeps working as it does today. |
| 12 | "Base it on BeReal", built to a senior standard. The how is Claude's call. |

### Owner change, 2026-11-30

After seeing the built hub, the owner found the big camera card too invasive. They want to
open the app and see their friends' photos and their own in order. They want to encourage
posting photos, not adding drinks. The hub becomes:

- **Feed first:** the hub opens straight onto photo posts, the owner's and friends', newest
  first. The Live now row stays above them.
- **One floating control, bottom centre:**
  - During a night: a clean round camera button that opens the night camera directly.
  - With no night: "Start a night to post", which opens CreateEventView and stays on the hub.
  - As built (PR #87, approved mock): during a night the control is a dock that also has
    "Your night ›", which opens the night screen on Nights; with no night it reads "Start a night".
- **No drinks on the hub:** the night card goes, with its status line, + Drink, the hub safety
  rows and the photo invitation. Drinks are added on the night screen, which keeps its own
  driving-limit and ceiling warnings (DrinkGate).
- **Unchanged:** everything else here: posting rules, the stamp, the camera, the backend.
  Incognito and no-username shots still stay on the phone.

## Goals

- Opening the app lands on friends' photos and, during a night, on the camera.
- From "+ Drink" to a posted photo in two taps (Take photo, shutter).
- A post looks and feels like BeReal: big portrait photo, the other camera inset in the
  corner, live status in the header, reactions and comments under it.
- Posts are private to accepted friends, moderated before anyone sees them, and
  disappear with the night.

## Non-goals

- Captions, filters, stickers, editing, or posting from the photo library.
- A public or "discovery" feed. Friends only.
- A push for every photo a friend posts (possible follow-up, see the end).
- Changing what Pro sells. The paywall already says "Always free: … friends"; posting is free.
- The ads on/off switch and the free calendar (another session).

## Anti-goals (a failure even if it works)

- Anything that ranks, scores or compares friends by drinks or BAC. App Store guideline 1.4.3.
- Copy that celebrates drinking: no confetti, counters, "Drink 5!", streaks or "most drinks".
- A photo visible to anyone before moderation passes, or to anyone who isn't a friend.
- A photo from an incognito night leaving the phone, ever.
- Dropping today's safety warnings (driving limit, BAC ceiling) when the drink is added from the hub.

## App Store risk (1.4.3, 1.2), recorded

- 1.4.3, encouraging excessive drinking: the owner accepted the risk of an always-on photo
  invitation. Mitigations kept: the invitation copy is about the moment, never the drink
  ("Snap the moment"); no stage word on photos; no rankings; App Store screenshots should
  show group photos and the friends row, not a high BAC. Worst case is one rejected build.
- 1.2, user-generated content: photos must have moderation (SafeSearch before visible),
  report, and block. Block and report already exist for profiles and comments; extend them
  to photos.

## Approaches considered

**Where photos live and how they get there**

1. **Callable upload, like avatars (chosen).** The app sends the JPEGs to a `postNightPhoto`
   callable. The server runs SafeSearch, writes the files to Storage through the Admin SDK
   (Storage rules stay deny-all) with token download URLs, and creates the post document.
   Nothing is visible until it passes. Same pattern as `setAvatar` (functions/avatar.js),
   which is proven in production.
2. Client uploads straight to Storage, moderation afterwards in a Storage trigger. Faster
   upload, but the photo is readable before it is checked, which breaks the rule the
   friends design set for avatars.
3. Photo URLs inside the `shared_nights` document. Reuses its friend rules, but every photo
   rewrites the night document, and per-photo reactions and deletion get awkward.

**Feed shape** — the owner picked one post per photo (the "A" mockup).

**Camera**

1. **Custom dual camera, BeReal-style (chosen).** One shutter captures the back and front
   cameras together (`AVCaptureMultiCamSession`, supported on every iOS 18 device, all
   A12 or later). It posts immediately. The preview shows the stamp friends will see.
2. Keep `UIImagePickerController`. No dual photo, a forced "Use Photo" confirm step, and a
   photo-library fallback — the opposite of "take it and it posts".

## The design

### 1. Navigation

- `AppState.selectedTab` starts on `.social`. The switch at the top reads **Social | Nights**:
  Social first, and Home renamed "Nights" (icon `moon.stars.fill`). A tab named "Home" that
  isn't where the app opens reads as a bug. *(Claude's call.)*
- Everything else about the switch stays: both stacks stay alive, each keeps its place, and
  pushes, links and the lock-screen camera route as they do today.
- Sign-out still resets to the default tab, which is now Social. Signed-out people still get
  AuthView; the account requirement is unchanged.
- The username step (ChooseUsernameView) now meets people on first launch after onboarding,
  since Social is the first screen. Its copy should say why: friends see your posts by your
  username.

### 2. The hub, top to bottom

**Top bar** — unchanged: search on the left, the Social | Nights switch in the middle, your
avatar on the right (profile).

**Your card** — *superseded 2026-11-30 by the floating control (see "Owner change").* One card, three states:

- *No night:* camera glyph, "Start a night to post", "Your photos go to friends while your
  night is on.", and **Start night**. It opens CreateEventView (with its Incognito switch)
  and, when started from the hub, stays on the hub instead of pushing the night screen, so
  the camera card appears right there.
- *Night running:* a big round camera button, **Post a photo**, and under it a status line:
  last drink · drink N · BAC in stage colour · ● elapsed time. **+ Drink** sits under it.
  Tapping the status line opens your night screen.
- *Incognito night:* the same card, with "Incognito · photos stay on your phone" in place of
  "Post a photo". The camera still works and saves to the night (for the video); nothing is
  posted.

**Live now row** — a horizontal row of friends' avatars, like story rings: green ring for a
live night, grey for one that ended in the last 24 hours, live first. Tapping opens that
friend's night (today's FriendNightView: curve, drinks, the night's reactions and comments).
This is how a friend who is out but hasn't posted stays visible, and where today's night
cards go. *(Claude's call: night cards leave the feed, reachable from this row.)*

**Feed** — photo posts from friends and from you, newest first, from nights still in their
24 hours. Pull to refresh.

- No friends yet: today's empty state with **Add a friend**.
- Friends, no photos: "No photos from your friends yet. They'll show up here as their nights
  get going." with the Live now row still on top.

### 3. A post

- **Header:** avatar, `@username` ("You" for yours), and one status: **● Live · 4m** while the
  poster's night is still running (green), otherwise **3h ago**. Tapping the avatar or name
  opens their profile; tapping **● Live** opens their night.
- **Photo:** portrait 3:4, 16 pt corners, full width. The other camera sits top-left as a
  small rounded inset with a white edge; tapping it swaps the two with a spring.
  Double-tapping the photo sends the default reaction, with a haptic, and a big 🍻 pops on
  the photo and fades (a plain fade under Reduce Motion; owner's call, 2026-11-30).
  Pinching grows and moves the photo inside its frame, under the fingers, and it eases back
  on release (like BeReal; owner's call, 2026-12-25); no double-tap zoom.
- **Stamp:** bottom-left, on a dark frosted chip: `🍸 Margarita · drink 3 · 0.061%`. The
  BAC is coloured by stage, with no stage word. With "Show BAC on my photos" off it is
  `🍸 Margarita · drink 3`. With no drinks yet it is `Night just started`.
- **Under it:** today's ReactionBar and comment count, per photo. Comments open a thread
  sheet like today's.
- **⋯ menu:** yours: **Delete photo**. Theirs: **Report photo** (then offers block, like
  today's reports) and **Block @user**.

The stamp is drawn by the app from fields on the post, not burned into the JPEG. It stays
sharp, follows the switch, and keeps BAC out of the image itself. *(Claude's call.)*

### 4. Adding a drink from the hub, and the invitation

*Superseded 2026-11-30: the hub no longer adds drinks or shows an invitation (see "Owner
change"). Kept for the record; DrinkGate itself stays, used by the night screen.*

1. **+ Drink** opens today's drink picker (DrinkPickerList) as a sheet.
2. Picking a drink runs **the same checks as the night screen**: the driving-limit and
   BAC-ceiling warning sheet with water / snack / wait / drink anyway. That logic moves out
   of `ActiveEventView.handleDrinkTap` into one shared place that both screens call, so the
   two can never drift apart.
3. Once the drink is logged (directly or through "drink anyway"), the sheet closes and the
   **invitation** appears. The camera button springs up and grows into a card:
   - "Margarita added"
   - "Snap the moment? It posts to your friends." (incognito: "It stays on your phone.")
   - **Take photo** (primary), **Not now**
   - A thin ring around the camera icon runs down for 10 s, then the card folds back into the
     button. A light haptic when it appears. Under Reduce Motion it fades in instead.
4. It shows after every drink added from the hub, at any BAC, in driving mode too (owner's
   decision 6). Drinks added on the night screen, the widget, the Watch or the Live Activity
   don't show it: those aren't the hub.

### 5. The camera

A full-screen cover, built on AVFoundation:

- Live back-camera preview, with the front camera as a small inset top-left (tap to make it
  the big one). Flash and flip controls; a big white shutter at the bottom, in thumb reach.
- Above the shutter, the stamp exactly as friends will see it, so nobody is surprised.
- One shutter press captures both cameras. The cover closes at once and a notice says
  **Posted · Undo** for 5 s. Undo deletes the post. No preview or confirm step.
- If the camera permission is missing: a short screen explaining that photos post to your
  friends during a night, then the system prompt. If denied: the same screen with **Open
  Settings**. The rest of the hub keeps working.
- It replaces today's camera everywhere a night photo is taken: the hub, the camera button
  on the night screen, and the lock-screen camera from the Live Activity (presented by
  RootView today). There is no photo-library fallback; the camera is required.
- If the device can't run both cameras at once (not expected on iOS 18), it captures the
  back camera alone and the post has no inset.

### 6. What happens to a photo

1. **On the phone:** both captures are composited (back photo with the front inset baked in)
   and saved with NightPhotoStore, exactly like a photo today. The story video and the
   night's photo timeline keep working unchanged.
2. **Posting**, unless the night is incognito: the back photo (long edge 1440 px) and the
   front photo (long edge 720 px), as JPEG, go to `postNightPhoto` along with the stamp
   fields: last drink name and icon, drink number, BAC (left out entirely when the switch is
   off), the night's start time, and the time taken.
3. **Offline or failure:** posts wait in a small on-disk queue (the files are already on
   the phone) and retry on reconnect and on foreground, with backoff. Your own post shows
   "Posting…" in the feed until it lands, then "Couldn't post · Retry" after the last failed
   attempt.
4. **Moderation:** SafeSearch runs on both images, failing closed, with the same thresholds
   as avatars. If it fails, nothing is stored and the app says "That photo can't be posted."
   The local copy stays.
5. **Lifetime:** a post is visible exactly as long as its night is: until 24 hours after the
   night ends, the same lifetime as the night card today. Posts hang off the night (see
   Backend), so nothing has to move their expiry.
6. **Incognito turned on mid-night:** the shared night is deleted as today, which hides every
   post of that night at once (the rules check the night), and the existing delete trigger
   then removes the posts, their files and threads.
7. **Deleted night, deleted account, blocked friend:** a deleted night takes its posts with
   it. Account deletion removes the posts, their files and their threads. Blocking removes
   the friendship, so the posts are no longer readable.

### 7. Backend

- **Firestore:** `night_photos/{uid}/nights/{startedAt}/photos/{photoId}`, written only by
  functions. `startedAt` is the shared night's `started_at` in ms; `photoId` is a Firestore
  auto id (never contains `_`). Fields: `taken_at`, `main_url`, `inset_url?`, `drink_name?`,
  `drink_icon?`, `drink_number`, `bac?`, `expires_at` (TTL garbage collection only, like
  thread docs). Readable (get and list) by the owner, and by accepted friends while that
  night is visible — the same check `night_threads` makes today: the main `shared_nights`
  doc holds that `started_at` and is unexpired, or its unexpired ended copy exists. The
  check uses only path variables, so a friend can list a night's photos with a plain query.
  The app already knows each friend's visible nights (FriendsStore), so it listens to the
  photos of exactly those nights.
- **Storage:** `night_photos/{uid}/{startedAt}/{photoId}_main.jpg` and `_inset.jpg`, Admin
  SDK with token URLs. Storage rules stay deny-all.
- **Callables:** `postNightPhoto` (validates the night is the caller's current shared night
  and not incognito, sizes, SafeSearch, writes, returns the post), `deleteNightPhoto`
  (owner), `reportPhoto` (or a new kind on `reportUser`, whose `photo` kind today means the
  avatar).
- **Reactions and comments per photo** reuse the night-thread machinery (interactions.js):
  same reactions, limits, mentions, block filtering and push preferences. A photo's thread
  is `night_threads/{owner}_{startedAt}_{photoId}`, so the existing rules (which split the
  key and check the night) keep working, plus a check that the photo still exists. The
  callables take an optional `photoId`. Pushes read "@x reacted to your photo" and "@x
  commented on your photo".
- **Triggers:** the existing triggers that run when a shared night (or its ended copy) is
  deleted also delete that night's photos, files and photo threads. A daily sweep deletes
  Storage files whose night is gone (TTL removes the Firestore docs but not files).
- **Account deletion** (accounts.js) adds `night_photos/{uid}`, the Storage prefix and the
  photo threads.
- **Limits:** a cap on posts per night (for example 50) and a per-minute rate limit, so a
  stuck client or a bad actor can't run up Vision and Storage costs.
- **Cost:** Cloud Vision SafeSearch is 2 units per post (1,000 free a month, then about
  US$1.50 per 1,000). Storage for 24–48 hours is negligible.

### 8. Telling people, and keeping it honest *(Claude's calls, after review)*

- **One-time notice before the first post.** People already use the night-screen and
  lock-screen cameras for private story photos, and today's camera permission text promises
  "Photos stay on this iPhone and are not uploaded." The first time the new camera opens on
  a non-incognito night, a short sheet says: "Your night photos now post to your friends.
  Incognito nights stay on your phone." with **Got it**. Once per account (a flag synced with
  the profile, like the other social settings). One extra tap, once, is worth not surprising
  anyone with an upload.
- **Rewrite `NSCameraUsageDescription`**: "Take photos during your night. They post to your
  friends with your drink and BAC, unless the night is incognito." Update
  `docs/APP-REVIEW-NOTES.md` (the friends section) for photo posts, their moderation and
  reports.
- **Reported photos.** Reporting a photo hides it for the reporter at once, emails the
  developer like other reports, and stores a copy of the image and its fields under
  `reports/photos/` in Storage for 30 days, outside the night's lifetime and account
  deletion, so a report can still be reviewed after the post is gone (the review notes
  promise action within 24 hours). Taking a photo down for everyone is done from the
  Firebase console; no admin screen in this work.
- **The phone copy and the post are one photo.** Each photo saved on the phone remembers its
  post. Undo, **Delete photo** on the post, and deleting it in the night's story all remove
  both. Nobody is left thinking a photo is gone while friends can still see it.

### 9. Profile

- New switch under the profile's social settings: **Show BAC on my photos**, on by default,
  synced with the account like the other social settings. It affects new posts only.
- Today's "Incognito by default" switch stays where it is.

## Constraints

- SwiftUI, iOS 18, Swift 5 mode, default MainActor isolation; Firebase backend; production
  project `device-streaming-8326abff`.
- No local Xcode: Swift compiles only in CI (macOS job). Every new Swift file needs its four
  `project.pbxproj` entries, and new `siptrackTests/` files must be registered there too.
  Tests use Swift Testing.
- The camera can't run in the CI simulator. Capture, the dual inset and permission flows can
  only be checked on a device (TestFlight). Everything around them is unit-tested.
- Functions deploy only after a merge to `main` and the owner's production approval; any new
  `define*` param needs a dotenv value. The app must cope with the callables not being live
  yet (posts wait in the queue).
- UI copy in English; commit messages single-line.
- An account is required to track nights; that doesn't change.

## Delivery

PRs into `dev`, each with green CI, nothing to `main` without the owner's OK:

1. **Backend:** photo posts collection, rules and rules tests, callables, per-photo threads,
   triggers, sweep, account deletion, limits.
2. **App, hub first:** opens on Social, Social | Nights, your card (three states), + Drink
   from the hub with the shared drink-logging checks, the invitation, start-a-night staying
   on the hub.
3. **App, photos:** the camera, the posting queue, posts in the feed, the Live now row,
   per-photo reactions and comments, delete / report / block, the BAC switch, and the night
   screen and lock-screen cameras switched to the new camera.

The release that ships this bumps the version (1.0.12) in all 14 entries, per the repo rule.

**Open for the owner, before release:** the camera, dual capture and posting can only be
tried on a real phone, and TestFlight and the backend deploy run only from `main`. Either a
`dev` → `main` release once all three PRs are in (1.0.12 to TestFlight plus a production
backend deploy, which takes everything else waiting on `dev` with it), or a TestFlight lane
from `dev` (costs Apple certificates). This doesn't change the build order; it decides when
the camera first runs on a phone.

## Left to the builder

- Exact sizes, spacing and animation curves, within the existing AppColors and type styles.
- The upload queue's backoff numbers and persistence format.
- How per-photo threads are keyed and how interactions.js is generalised.
- The posts-per-night cap and the rate limit values.
- Whether the photo-age label refreshes on the feed's existing 30 s timeline (it should).

## Possible follow-ups (not in this work)

- A push when a friend posts their first photo of the night.
- RealMoji-style selfie reactions.
- Sharing a post outside the app as an image with the stamp.
