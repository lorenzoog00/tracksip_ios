# Photo posts (app) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every photo taken during a non-incognito night posts to friends from a BeReal-style dual camera, and the hub's feed becomes those photo posts with a Live now row.

**Architecture:** Pure models and policies (`PhotoPost`, `PhotoPostQueue` state, `PhotoFeedOrdering`, `PostStatusLabel`, `DualCaptureLayout`) are unit-tested. `PhotoPostCenter` owns posting: it saves the composite with `NightPhotoStore`, links the local photo to its post, queues uploads on disk and retries, and deletes both together. `PhotoFeedStore` listens to the photos of every visible night FriendsStore already knows. The camera is an AVFoundation multi-cam full-screen cover used by the hub, the night screen and the lock-screen button. Reactions and comments reuse `NightThreadStore` with a photo-scoped `NightKey`.

**Tech Stack:** SwiftUI, AVFoundation (`AVCaptureMultiCamSession`), Firebase Firestore iOS SDK, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-29-social-first-photo-posts-design.md` (sections 2, 3, 5, 6, 8, 9). Backend contract: `docs/superpowers/plans/2026-11-29-photo-posts-backend.md` (PR #84).

## Global Constraints

- Builds on branch `feat/social-hub` (HubNightCard with its camera cover and inline photo invitation, HubDrinkSheet, PhotoPromptCard, PhotoStamp, DrinkGate, AppTab.launch, NoticeHostStack exist there). Today every night camera is `NightCameraPicker` (UIImagePickerController) saving via `NightPhotoStore.save`: in HubNightCard, ActiveEventView's toolbar, and `LockScreenCamera` (presented by RootView) — all three move to `NightCameraView` + `PhotoPostCenter`.
- Reconcile from my own posts: when the listener on my own night delivers a post whose id matches a queued or failed entry, drop that entry (it posted; covers a lost response followed by an `out-of-range` retry).
- No local Swift toolchain: CI's macOS job is the only compile. Re-read every line for compile errors and MainActor isolation.
- Every new app or test Swift file needs its four `project.pbxproj` entries with fresh unique 24-hex IDs, copied from a neighbour's shape.
- Swift Testing for tests; suites touching app types are `@MainActor`.
- Callable error contract (backend PR #84): `out-of-range` and `invalid-argument` and `permission-denied` are final (give up; `out-of-range` = photo limit or "This night is over."); `failed-precondition` is retried only while `now < takenAt + 600 s` ("Start a night to post." = shared night not synced yet); `resource-exhausted` ("Slow down a little."), `unavailable` and network errors are transient. The queue sends at most one post at a time and spaces calls ≥ 5 s apart. Posting is idempotent by the client `photoId`: retries reuse it; Undo or delete of a post still uploading waits for that call, then deletes by the same `photoId`.
- Callables (exact names and payloads): `postNightPhoto {photoId (client-generated, 20 chars [A-Za-z0-9]), startedAt, takenAt, mainJpegBase64, insetJpegBase64?, drinkName?, drinkIcon?, drinkNumber, bac?}` → `{id, started_at, taken_at, main_url, inset_url, drink_name, drink_icon, drink_number, bac}`; `deleteNightPhoto {startedAt, photoId}`; `reportUser {targetUid, kind: "post", startedAt, photoId}`; thread callables (`reactToNight`, `addComment`, `deleteComment`, `getNightThread`) take optional `photoId`.
- Firestore read path: `night_photos/{uid}/nights/{startedAtMs}/photos` (list, order by `taken_at` descending, limit 50). Thread key for a photo: `{owner}_{startedAt}_{photoId}`. Push payload adds `photo_id`; register push feature `"photos"`.
- Upload sizes: main (back) long edge 1440 px JPEG q 0.8 (≤ 1,500,000 bytes, step quality down to 0.6 if over); inset (front) long edge 720 px q 0.8 (≤ 512 KiB).
- Copy: "Posted" notice with "Undo" (5 s) · "Posting…" · "Couldn't post" + "Retry" · "That photo can't be posted." · "Your night photos now post to your friends. Incognito nights stay on your phone." + "Got it" · "Show BAC on my photos" · "Delete photo" · "Report photo" · "Block @{username}" · "Live now" · "No photos from your friends yet. They'll show up here as their nights get going." · camera permission: "Photos post to your friends during a night." + "Open Settings" · `NSCameraUsageDescription`: "Take photos during your night. They post to your friends with your drink and BAC, unless the night is incognito."
- Post header status: "● Live · 4m" (green) while the poster's night is live, else "3h ago" / "just now" (reuse `FriendNightFormat.ago`-style minutes/hours).
- Stamp on posts: `PhotoStamp.text(drinkName:drinkNumber:bac:)`, BAC part coloured by stage; no stage word.
- Profile keys: `show_bac_on_photos` written only when false; `photo_posts_notice_seen` written only when true (old rules reject unknown keys until the backend deploys).
- Incognito night: nothing is uploaded, ever; the camera still saves locally.
- Commit messages: one line, no body. Implementers do not push.

## Review Focus

- The camera is shut while a post is still queued and the app is killed → the post is retried on next launch from the on-disk queue (Task 2 test on queue persistence round trip).
- The night ends before a queued post uploads → `failed-precondition` is retried only within 10 minutes of `takenAt`, then the post is marked failed, never retried forever (Task 2 test).
- Deleting a photo in the night's story while its upload is still queued → the queue entry is cancelled and nothing is uploaded later (Task 2 test).
- A friend's night moves from main doc to ended copy while their photos are on screen → the feed keeps them (listener keyed by owner + startedAt, Task 4 test on merge).
- Someone reported a photo → it disappears for them at once and stays hidden after relaunch (Task 4 test on the hidden set).

---

### Task 1: Photo-scoped thread keys and push routing

**Files:**
- Modify: `SipTrack/Social/NightThread.swift` (`NightKey`)
- Modify: `Firebase/FirebaseManager.swift` (thread callables, `pushFeatures`)
- Modify: `SipTrack/Core/PushRegistration.swift` (`PushRoute.thread` gains `photoId: String?`)
- Modify: `SipTrack/SipTrackApp.swift` (route → `pendingThread`)
- Create: `siptrackTests/PhotoPostsTests.swift` (+ pbxproj)

**Interfaces:**
- Produces: `NightKey(owner:startedAt:photoId: String? = nil)`; `id` = `"\(owner)_\(startedAt)"` or `"\(owner)_\(startedAt)_\(photoId)"`; thread callables include `"photoId"` only when set; `PushRoute.thread(owner:startedAt:photoId:)`; `Self.pushFeatures` includes `"photos"`.

- [ ] Step 1: failing tests — `nightKeyIdWithoutPhoto` (`"u_123"`), `nightKeyIdWithPhoto` (`"u_123_abc"`), `pushRouteParsesPhotoId` (userInfo with `photo_id: "abc"` → `.thread(owner: "u", startedAt: 123, photoId: "abc")`), `pushRouteWithoutPhotoId` (photoId nil), `pushRouteRejectsBadPhotoId` (`"a/b"` or `"a_b"` → photoId nil).
- [ ] Step 2: implement; update every `NightKey(owner:startedAt:)` and `.thread(` call site to compile (default nil keeps most unchanged).
- [ ] Step 3: commit `Scope night thread keys and thread pushes to a photo when there is one`

### Task 2: Posting, the on-disk queue, and one photo everywhere

**Files:**
- Create: `SipTrack/Social/PhotoPost.swift` (+ pbxproj) — `PhotoPost` model and parse
- Create: `SipTrack/Social/PhotoPostCenter.swift` (+ pbxproj) — queue, links, upload, delete
- Modify: `Firebase/FirebaseManager.swift` (`postNightPhoto`, `deleteNightPhoto`, `reportPost`)
- Modify: `SipTrack/Views/Summary/StoriesView.swift:94-95` (delete goes through `PhotoPostCenter`)
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated struct PhotoPost: Identifiable, Equatable { id, owner, startedAt: Int64, takenAt: Date, mainURL: URL, insetURL: URL?, drinkName: String?, drinkIcon: String?, drinkNumber: Int, bac: Double? ; static func parse(_ dict: [String: Any], id: String, owner: String, startedAt: Int64) -> PhotoPost? }` (accepts Firestore doc data with `taken_at` ms and the callable's DTO).
  - `nonisolated struct QueuedPost: Codable, Equatable { photoId (generated once at capture: 20 random [A-Za-z0-9]), localAssetId, eventId, startedAt: Int64, takenAt: Date, drinkName?, drinkIcon?, drinkNumber, bac?, attempts: Int, nextAttemptAt: Date, state: State (.waiting, .uploading, .failed) }`.
  - `nonisolated enum PostRetryPolicy { static func next(after error: PostError, attempts: Int, takenAt: Date, now: Date) -> Date? }` — nil = give up. `PostError` = `.notLiveYet` (failed-precondition; retry while `now < takenAt + 600 s`), `.transient` (network, unavailable, resource-exhausted; backoff 15, 60, 300, 900 s then every 900 s, give up after 24 h), `.rejected` (invalid-argument, permission-denied, out-of-range; give up). `static func classify(_ error: Error) -> PostError` reads `FirebaseManager.callableStatusKey` ("FAILED_PRECONDITION", "OUT_OF_RANGE", "RESOURCE_EXHAUSTED", "UNAVAILABLE", "INVALID_ARGUMENT", "PERMISSION_DENIED"); anything without a status (network) is `.transient`.
  - `@MainActor final class PhotoPostCenter: ObservableObject { static let shared; @Published private(set) var pending: [QueuedPost]; func post(image composite: UIImage, back: UIImage, front: UIImage?, event: NightEvent, stamp: PhotoStamp) -> StoryAsset?; func retry(_ localAssetId: String); func delete(localAssetId: String) async; func deletePost(_ post: PhotoPost) async; func resume() }` — saves the composite locally (`NightPhotoStore.save`), returns nil without uploading for incognito nights, keeps back/front JPEGs for the queue in Application Support until uploaded, persists the queue and the `localAssetId ↔ (startedAt, photoId)` links as JSON in Application Support, runs uploads on `resume()` (app foreground, launch, after each enqueue), and deletes both sides in `delete`/`deletePost`.
- [ ] Step 1: failing tests — `parsesFirestorePost`, `parsesCallableDTO`, `rejectsPostWithoutMainURL`, `notLiveYetRetriesOnlyTenMinutes`, `transientBacksOffThenGivesUp`, `rejectedGivesUpAtOnce`, `queueRoundTripsThroughJSON`, `deletingAQueuedPhotoCancelsItsUpload` (center with an injected uploader and temp folder: enqueue, delete, resume → uploader never called), `incognitoNightDropsQueuedPosts` (the event turned incognito before resume → entry dropped, uploader never called). A `.rejected` failure publishes `lastRejection` so the UI shows "That photo can't be posted." once.
- [ ] Step 2: implement with an injectable uploader protocol (`PhotoUploading`) and storage folder so tests never touch Firebase or real files.
- [ ] Step 3: StoriesView delete → `Task { await PhotoPostCenter.shared.delete(localAssetId: asset.id) }` (which also removes the local file).
- [ ] Step 4: commit `Post night photos through an on-disk queue that retries, and delete the phone copy and the post together`

### Task 3: The dual camera

**Files:**
- Create: `SipTrack/Views/Camera/DualCamera.swift` (+ pbxproj; new `Camera` group) — `DualCameraController` (session, capture) and `DualCaptureLayout`
- Create: `SipTrack/Views/Camera/NightCameraView.swift` (+ pbxproj) — full-screen UI, permission screen
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated enum DualCaptureLayout { static func insetRect(in size: CGSize) -> CGRect }` — inset width 28% of the main width, 3:4, 16 pt from the top-left (scaled to pixel size), and `static func composite(back: UIImage, front: UIImage?) -> UIImage` (front drawn into `insetRect` with 12-pt-equivalent corner radius and a 3-pt-equivalent white border).
  - `final class DualCameraController: NSObject, ObservableObject` — `start()`, `stop()`, `capture() async throws -> (back: UIImage, front: UIImage?)`, `@Published isFlashOn`, `@Published frontIsMain`, `swapCameras()`, uses `AVCaptureMultiCamSession` when `isMultiCamSupported`, else a single back-camera `AVCaptureSession` (front nil). Session work on a private serial queue; preview layers bound with `AVCaptureVideoPreviewLayer(sessionWithNoConnection:)`.
  - `struct NightCameraView: View { let event: NightEvent; let onCaptured: (UIImage, UIImage?) -> Void; let onClose: () -> Void }` — live back preview full screen, front preview inset top-left (tap swaps), flash and close at top, the `PhotoStamp` line above a 72 pt white shutter at the bottom. Permission not determined → short screen "Photos post to your friends during a night." then the system prompt; denied → same screen with "Open Settings".
- [ ] Step 1: failing tests — `insetRectIsTwentyEightPercentAtTopLeft` (size 1440×1920 → width 403.2, height 537.6, origin 16×scale), `compositeKeepsBackSize`, `compositeWithoutFrontReturnsBack`.
- [ ] Step 2: implement. Note in the report that capture can only be verified on a device.
- [ ] Step 3: commit `Add the BeReal-style dual camera for night photos`

### Task 4: Live photos from friends

**Files:**
- Create: `SipTrack/Social/PhotoFeedStore.swift` (+ pbxproj)
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces:**
- Consumes: `FriendsStore.feed`, `FriendsStore.myNights`, `FriendsStore.myProfile`, `blockedUidSet`; `PhotoPost.parse`; `PhotoPostCenter.pending`.
- Produces:
  - `nonisolated struct PhotoFeedItem: Identifiable { var profile: FriendProfile; var night: SharedNight; var post: PhotoPost; var isMine: Bool; id = post.id }`.
  - `nonisolated enum PhotoFeedOrdering { static func items(posts: [String: [PhotoPost]], nights: [FeedItem], mine: [FeedItem], hidden: Set<String>, blocked: Set<String>) -> [PhotoFeedItem]; static func liveRow(nights: [FeedItem], now: Date) -> [FeedItem] }` — posts keyed by `"{owner}_{startedAt}"`; newest `takenAt` first; drops hidden ids and blocked owners; live row = friends' nights, live first (by start, newest first) then ended within 24 h (by end, newest first), one per friend.
  - `@MainActor final class PhotoFeedStore: ObservableObject { @Published private(set) var items: [PhotoFeedItem]; func hide(_ postId: String) }` — attaches one snapshot listener per visible night (`night_photos/{uid}/nights/{startedAt}/photos`, `order(by: "taken_at", descending: true).limit(to: 50)`), detaches when the night leaves FriendsStore, persists hidden ids in `UserDefaults` per signed-in uid.
- [ ] Step 1: failing tests — `newestPhotoFirstAcrossFriends`, `hiddenAndBlockedAreDropped`, `endedCopyKeepsItsPhotos` (night key unchanged when the night moves to an ended copy), `liveRowLiveFirstThenRecentlyEnded`, `liveRowOneEntryPerFriend`.
- [ ] Step 2: implement; owned by `SocialRootView` as a `@StateObject`, started from FriendsStore changes.
- [ ] Step 3: commit `Listen to the photos of every night friends are sharing and order them newest first`

### Task 5: Posts in the hub

**Files:**
- Create: `SipTrack/Views/Social/PhotoPostCard.swift` (+ pbxproj)
- Create: `SipTrack/Views/Social/LiveNowRow.swift` (+ pbxproj)
- Modify: `SipTrack/Views/Social/FeedView.swift` (hub card → Live now row → photo posts; night cards removed from the feed)
- Modify: `SipTrack/Views/Social/HubNightCard.swift`, `SipTrack/Views/Event/ActiveEventView.swift`, `SipTrack/Views/RootView.swift` + `SipTrack/Core/NightPhotoStore.swift` (`LockScreenCamera` presents `NightCameraView` in a `UIHostingController`): every night camera becomes `NightCameraView` → `PhotoPostCenter.post`, then a "Posted" notice with "Undo" for 5 s (`NoticeCenter`), Undo → `PhotoPostCenter.delete`.
- Modify: `SipTrack/Info.plist` (`NSCameraUsageDescription`)
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces:**
- Produces: `nonisolated enum PostStatusLabel { static func text(takenAt: Date, nightIsLive: Bool, now: Date) -> String }` → `"● Live · 4m"`, `"● Live · just now"`, `"3h ago"`, `"just now"`. `struct PhotoPostCard: View` (header avatar / @username or "You" / status; 3:4 photo with `AsyncImage`, 16 pt corners; inset top-left that swaps on tap with a spring; double tap reacts with the default reaction + haptic; stamp chip bottom-left; `ReactionBar(store: NightThreadStore.store(for: NightKey(owner:startedAt:photoId:), ...))` and comment count → `NightThreadSheet(key:ownerName:)`; ⋯ menu: mine → "Delete photo"; theirs → "Report photo" (reportUser kind "post", then `PhotoFeedStore.hide`, then the existing offer to block) and "Block @user"; my queued posts show "Posting…" or "Couldn't post" + "Retry"). `struct LiveNowRow: View` (36 pt avatars in a 2 pt ring, green when live, grey when ended; tap → `FriendNightView(item:)`).
- [ ] Step 1: failing tests — `liveStatusShowsMinutes`, `endedStatusShowsHoursAgo`, `justNowUnderAMinute`.
- [ ] Step 2: implement the card, the row, the feed layout and empty states ("No photos from your friends yet. They'll show up here as their nights get going."; no friends → today's add-friend empty state).
- [ ] Step 3: swap every night camera to `NightCameraView` + `PhotoPostCenter`; update the Info.plist string; `PhotoPostCenter.shared.resume()` on scene active.
- [ ] Step 4: commit `Show friends' photo posts in the hub and post every night photo from the new camera`

### Task 6: BAC switch and the first-post notice

**Files:**
- Modify: `SipTrack/Models/UserProfile.swift` (`showBACOnPhotos = true`, `photoPostsNoticeSeen = false`, coding keys)
- Modify: `Firebase/FirebaseManager.swift` (encode near line 618, decode near line 757)
- Modify: `SipTrack/Views/Social/SocialProfileView.swift` (toggle under the Incognito by default row)
- Modify: `SipTrack/Views/Camera/NightCameraView.swift` (one-time notice sheet before the first non-incognito capture)
- Modify: `SipTrack/Views/Social/HubNightCard.swift` and the capture path (stamp uses `showBAC: userProfile.showBACOnPhotos`)
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces:**
- Produces: `nonisolated enum ProfilePhotoKeys { static func encode(showBAC: Bool, noticeSeen: Bool, into data: inout [String: Any]) }` — sets `show_bac_on_photos: false` only when `showBAC` is false and `photo_posts_notice_seen: true` only when seen; decode defaults true / false.
- [ ] Step 1: failing tests — `defaultsAreNotWritten`, `changedValuesAreWritten`, `profileDecodesMissingKeysToDefaults`.
- [ ] Step 2: implement; the notice sheet: "Your night photos now post to your friends. Incognito nights stay on your phone." + "Got it", shown once when `photoPostsNoticeSeen` is false and the night is not incognito, then sets the flag and syncs.
- [ ] Step 3: commit `Add Show BAC on my photos and a one-time notice that night photos now post`

### Task 7: Posting polish (from Task 5's review)

**Files:**
- Modify: `SipTrack/Constants/AppNotice.swift` or a new small toast in `SipTrack/Views/RootView.swift` (+ pbxproj if a new file)
- Modify: `SipTrack/Views/Camera/NightCameraView.swift` (`NightPhotoCapture`), `SipTrack/Views/Social/PhotoPostCard.swift`, `SipTrack/Views/Social/FeedView.swift`, `SipTrack/Views/Social/HubNightCard.swift`, `SipTrack/Views/Social/FriendActionDialogs.swift`, `SipTrack/SipTrackApp.swift`
- Test: `siptrackTests/PhotoPostsTests.swift`

**Interfaces / behaviour:**
- "Posted" with "Undo" is a non-modal toast (bottom, above the home indicator, no backdrop, 5 s, stays while VoiceOver is focused on it, never replaces or is replaced by a notice); rapid shots each show their own toast (newest wins). Safety notices are unaffected.
- A photo that saved locally but couldn't be queued shows "Couldn't post this photo. It's saved in your night." (toast).
- `URLCache.shared` sized for photo posts at launch (≈ 50 MB memory, 300 MB disk); a failed `AsyncImage` load offers "Tap to retry".
- Photo thread stores stop their listeners when their card disappears (or an LRU of ~20 stores), so a long feed doesn't hold 100 listeners.
- Reporting a second photo of the same friend while the first report is in flight is queued, not dropped.
- Delete confirmation copy matches the case: own post taken on this phone ("It's removed for your friends and from your night."), taken on another phone ("It's removed for your friends."), pending post ("It won't be posted.").
- The hub camera cover never strands a black screen: if the night is gone when it appears, it closes after presentation completes (or shows a Close button).

- [ ] **Step 1: Write failing tests** for the pure parts (toast queue: newest wins, expiry; delete-copy chooser; report queue per friend).
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Commit** `git commit -m "Polish posting: a non-modal Posted toast, image caching, fewer listeners and exact delete copy"`
