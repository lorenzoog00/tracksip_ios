import Foundation
import Observation

/// "Add photo" on the camera buttons after a drink (`PhotoNudge`): the Live Activity's
/// and the tab bar's. Cleared when it runs out or a photo is taken on that night.
@MainActor
@Observable
final class PhotoNudgeStore {
    private(set) var nudge: PhotoNudge?

    /// Whether night photos may post: unknown until my profile has answered (photos may post
    /// meanwhile), then whether there is a username. Kept in step with the friends store
    /// (`FriendsStore.postingIdentity`) by `AppContainer`.
    var postingIdentity: PostingIdentity = .unknown {
        // Known to have no username: nothing would post, so no "Add photo".
        didSet {
            if !postingIdentity.mayPost, let nudge {
                set(nil)
                cleared(nudge.eventId)
            }
        }
    }
    /// A nudge left a night's camera buttons: the lock screen redraws without it.
    @ObservationIgnored var cleared: (_ eventId: String) -> Void = { _ in }

    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var expiry: Task<Void, Never>?

    init(clock: any Clock<Duration> = ContinuousClock()) {
        self.clock = clock
    }

    /// A drink on `eventId`'s night: "Add photo" where the photo would post.
    func drinkLogged(on eventId: String, incognito: Bool, activeEventId: String?) {
        guard let nudge = PhotoNudge.after(drinkOn: eventId, activeEventId: activeEventId, incognito: incognito,
                                           identity: postingIdentity, now: Date())
        else { return }
        set(nudge)
    }

    /// A photo taken on `eventId`'s night: its camera buttons stop saying "Add photo".
    func photoTaken(on eventId: String) {
        guard nudge?.eventId == eventId else { return }
        set(nil)
        cleared(eventId)
    }

    /// Whether `night`'s camera says "Add photo" now.
    func shows(on night: NightEvent) -> Bool {
        until(for: night) != nil
    }

    /// When the lock screen's camera stops saying "Add photo", or nil when it doesn't.
    func until(for event: NightEvent) -> Date? {
        guard let nudge, nudge.shows(on: event.id, at: Date()), postingIdentity.canPost(during: event)
        else { return nil }
        return nudge.until
    }

    /// Replaces the nudge, and takes it off both camera buttons when it runs out. While the
    /// app is suspended the lock screen checks the time itself whenever it redraws.
    private func set(_ nudge: PhotoNudge?) {
        self.nudge = nudge
        expiry?.cancel()
        expiry = nil
        guard let nudge else { return }
        expiry = Task { [weak self, clock] in
            try? await clock.sleep(for: .seconds(max(0, nudge.until.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.nudge == nudge else { return }
            self.nudge = nil
            self.cleared(nudge.eventId)
        }
    }
}
