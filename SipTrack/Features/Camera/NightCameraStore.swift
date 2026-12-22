import Foundation
import Observation
import UIKit

/// What every night camera (the hub's, the night screen's, the lock screen's) reads and does
/// beyond its own capture: the night as it is now and its stamp, whether a shot posts, the
/// one-time notice, and what becomes of a shot once Post (or Save) is tapped. A shot that
/// posts is queued, and "Posted · Undo" comes once the server confirms it (`posted`); one
/// kept on the phone (`keepsOnPhone`) is only saved, with a light tap and never "Posted".
@MainActor
@Observable
final class NightCameraStore {
    /// How long "Posted" offers Undo.
    static let undoSeconds: TimeInterval = 5

    /// What the camera sets off beyond the stores: the toasts, the haptics, waking the
    /// posting function and the "Add photo" nudge.
    struct Effects {
        /// Wakes `postNightPhoto`, at most once a minute (`PostWarmUp`).
        var warmUpServer: () -> Void
        /// The camera buttons stop saying "Add photo" once the night has its photo.
        var photoTaken: (_ eventId: String) -> Void
        var playHaptic: (HapticPattern) -> Void
        var showToast: (Toast, _ seconds: TimeInterval) -> Void
    }

    /// Whether this account may post: unknown until my profile has answered (photos may post
    /// meanwhile), then whether there is a username. Kept in step by `AppContainer`.
    var postingIdentity: PostingIdentity = .unknown

    @ObservationIgnored private let nights: NightStore
    @ObservationIgnored private let catalog: DrinkCatalogStore
    @ObservationIgnored private let profile: ProfileStore
    @ObservationIgnored private let liveNight: LiveNightController
    @ObservationIgnored private let posting: PhotoPostCenter
    @ObservationIgnored private let monitoring: any Monitoring
    @ObservationIgnored private let effects: Effects

    init(nights: NightStore, catalog: DrinkCatalogStore, profile: ProfileStore, liveNight: LiveNightController,
         posting: PhotoPostCenter, monitoring: any Monitoring, effects: Effects) {
        self.nights = nights
        self.catalog = catalog
        self.profile = profile
        self.liveNight = liveNight
        self.posting = posting
        self.monitoring = monitoring
        self.effects = effects
    }

    // MARK: - Reading

    /// The night as it is now: it may turn incognito (or back) while the camera is up.
    func night(_ event: NightEvent) -> NightEvent {
        nights.events.first { $0.id == event.id } ?? event
    }

    /// A photo can only go to the running night.
    var activeEventId: String? { nights.activeEvent?.id }

    /// Why a shot on `night` stays on the phone, under the stamp; nil when it posts.
    func privateLine(for night: NightEvent) -> String? {
        PhotoPosting.privateLine(isIncognito: night.isIncognito, hasUsername: postingIdentity.mayPost)
    }

    /// The one-time "photos now post" notice is owed: up over the camera, shutter off.
    func noticeOwed(on night: NightEvent) -> Bool {
        PhotoNoticeGate.mustShow(isIncognito: night.isIncognito, hasUsername: postingIdentity.mayPost,
                                 seen: profile.userProfile.photoPostsNoticeSeen)
    }

    /// Off while the one-time notice is owed, so no photo posts before it is answered.
    func shutterEnabled(on night: NightEvent, cameraReady: Bool) -> Bool {
        PhotoNoticeGate.shutterEnabled(cameraReady: cameraReady, isIncognito: night.isIncognito,
                                       hasUsername: postingIdentity.mayPost,
                                       seen: profile.userProfile.photoPostsNoticeSeen)
    }

    /// The stamp now, as the preview shows it and the post carries it. Read again on every
    /// tick of the live night, so its BAC follows.
    func stamp(for eventId: String) -> PhotoStamp {
        _ = liveNight.bacTick
        return PhotoStamp.make(eventId: eventId, entries: nights.entries, drinkTypes: catalog.allDrinkTypes,
                               bac: nights.currentBAC(for: eventId), showBAC: profile.userProfile.showBACOnPhotos)
    }

    /// A shot that must stay on the phone: the night is incognito; my profile is known to
    /// have no username, so there is no shared night to post to (one not loaded yet may
    /// post: the server drops a post without a username); the night is no longer the running
    /// one (the server would turn it down as over); or the one-time notice is still owed. The
    /// shutter is off while the notice is owed, so that last case is only a shot already out
    /// when the night stopped being incognito: no photo ever posts before "Got it".
    func keepsOnPhone(_ night: NightEvent) -> Bool {
        guard PhotoPosting.posts(isIncognito: night.isIncognito, hasUsername: postingIdentity.mayPost) else {
            return true
        }
        guard activeEventId == night.id else { return true }
        return noticeOwed(on: night)
    }

    // MARK: - Doing

    /// "Got it", the notice's only answer.
    func answerNotice() {
        profile.edit { $0.photoPostsNoticeSeen = true }
    }

    /// Wakes the posting function as a camera opens on a night that posts, or as the app
    /// comes back to the front with that night running: the post a moment later then lands
    /// on a warm server.
    func warmUp(_ night: NightEvent) {
        guard !keepsOnPhone(night) else { return }
        effects.warmUpServer()
    }

    /// What a preview's Post button follows.
    func progress() -> PostProgress {
        PostProgress(center: posting)
    }

    func step(_ name: String, _ details: String) {
        monitoring.step(name, details)
    }

    /// Post (or Save) on the preview: `shot` as the camera arranged it at the shutter, on
    /// `event` as it is now. Says what became of it.
    @discardableResult
    func post(_ shot: TakenShot, on event: NightEvent) async -> CaptureOutcome {
        var night = self.night(event)
        // Saved exactly like an incognito shot: on the phone, never queued.
        if keepsOnPhone(night) { night.incognito = true }
        let outcome = await posting.postCapture(main: shot.main, inset: shot.inset, event: night, stamp: shot.stamp)
        // An open night screen recounts its photos.
        nights.photoRevision += 1
        if case .notSaved = outcome {} else { effects.photoTaken(night.id) }
        switch outcome {
        case .queued:
            // "Posted · Undo" comes when the server confirms it (`posted`), never before:
            // until then its card on the hub says "Posting…".
            effects.playHaptic(.light)
            Self.announce(String(localized: "Posting"))
        case .savedPrivately:
            effects.playHaptic(.light)
            // No toast on an incognito night, so VoiceOver hears it said.
            Self.announce(String(localized: "Saved to your night"))
        case .savedNotQueued:
            effects.playHaptic(.warning)
            effects.showToast(Toast(icon: "exclamationmark.circle.fill", tone: .danger,
                                    message: String(localized: "Couldn't post this photo. It's saved in your night.")),
                              Toast.defaultSeconds)
        case .notSaved:
            effects.playHaptic(.warning)
            effects.showToast(Toast(icon: "exclamationmark.circle.fill", tone: .danger,
                                    message: String(localized: "Couldn't save this photo.")), Toast.defaultSeconds)
        }
        return outcome
    }

    /// The server confirmed a post (`PhotoPostCenter.didPost`): the success tap now, as the
    /// preview's button says "Posted" or the card turns into the posted one, and "Posted ·
    /// Undo" once no night camera is up, its Undo there from its first frame and its 5 s
    /// counting from then.
    func posted(_ notice: PostedNotice) {
        step("heard", "photo=\(Breadcrumb.short(notice.photoId)) camera=\(NightCameraPresence.isShowing)")
        effects.playHaptic(.success)
        NightCameraPresence.whenGone { [weak self] in
            self?.showPosted(notice)
        }
    }

    /// "Posted · Undo".
    private func showPosted(_ notice: PostedNotice) {
        step("toast", "photo=\(Breadcrumb.short(notice.photoId))")
        let undo = ToastAction(String(localized: "Undo")) { [posting, nights] in
            Task { @MainActor in
                // Takes the photo off the night and the post off the feed.
                await posting.delete(localAssetId: notice.localAssetId)
                nights.photoRevision += 1
            }
        }
        effects.showToast(Toast(icon: "checkmark", tone: .success, message: String(localized: "Posted"), action: undo), Self.undoSeconds)
    }

    /// Queued behind what VoiceOver is saying already, such as the screen the camera closed
    /// onto.
    private static func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(
            string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
    }
}
