import ActivityKit
import Foundation
import SipTrackActivityKit

/// The "Red Wine added" on the card. Each tap on a lock-screen button shows its own and, a few
/// seconds later, is done with it; with two taps close together only the last one done takes
/// it down, so the second's message gets its full time.
nonisolated struct LockScreenMessage {
    private(set) var text: String?
    private var showing = 0

    mutating func show(_ title: String) {
        text = title
        showing += 1
    }

    mutating func done() {
        showing = max(0, showing - 1)
        if showing == 0 { text = nil }
    }
}

/// The calls to the push server, one at a time. Each carries the whole state, so one that a
/// newer one overtook while it waited is never sent: several taps with a bad signal leave one
/// call waiting, not a line of them. A call says whether the server took it.
@MainActor
final class LatestCallQueue {
    typealias Call = @MainActor () async -> Bool
    private var last: Task<Void, Never>?
    private var newest = 0
    /// The newest call, when it failed: an older state is never sent again.
    private var failed: Call?

    func send(_ call: @escaping Call) {
        newest += 1
        failed = nil
        let number = newest
        let previous = last
        last = Task {
            await previous?.value
            guard number == newest else { return }
            let taken = await call()
            if !taken, number == newest { failed = call }
        }
    }

    /// Waits for the newest call, and makes it once more if it failed.
    func finish() async {
        await last?.value
        guard let failed else { return }
        send(failed)
        await last?.value
    }
}

@MainActor
final class LiveActivityManager {

    static let shared = LiveActivityManager()
    private var activity: Activity<SipTrackActivityAttributes>?
    private init() {}

    // Server push. The lock screen cannot run code, so between app launches the
    // BAC only changes when a push arrives: the app hands the server this night's
    // projected curve plus the activity's push token, and the server sends the
    // value for "now" every few minutes (functions/live-activity.js).
    private var pushToken: String?
    /// How long a shown value is good for, after which iOS marks the card outdated: the
    /// server's unhurried pushes arrive when the system sees fit, and a BAC moves about
    /// 0.005 in twenty minutes.
    private static let goodFor: TimeInterval = 1200
    private var observedTokenFor: String?
    private var tokenWatch: Task<Void, Never>?
    private var lastTemplate: SipTrackActivityAttributes.ContentState?
    private var lastSamples: [[String: Any]] = []
    private var syncedToken: String?
    /// The non-BAC parts of the last state the server holds. The server pushes
    /// that state back every 5 minutes, so when these change (a water, which
    /// leaves the BAC curve alone, or new quick-add buttons) it must hear about
    /// it, or its next push puts the old hydration or buttons back on the lock screen.
    private var syncedContentKey: String?

    private static func contentKey(_ state: SipTrackActivityAttributes.ContentState) -> String {
        [
            "\(state.drinkCount)",
            "\(state.hydrationBalance ?? 0)",
            "\(state.currentDrinkStartedAt?.timeIntervalSince1970 ?? 0)",
            state.currentDrinkName ?? "",
            state.quickDrinks.map(\.id).joined(separator: ","),
            "\(state.photoNudgeUntil?.timeIntervalSince1970 ?? 0)",
        ].joined(separator: "|")
    }
    private var pendingUpdate: Task<Void, Never>?
    private let syncs = LatestCallQueue()

    /// Title for an alert on the next update, set by a lock-screen button.
    private var pendingAlert: String?

    /// Shown on the card while it has a text; `clearAction()` takes it down.
    private var action = LockScreenMessage()

    func alertOnNextUpdate(_ title: String) {
        pendingAlert = title
        action.show(title)
    }

    func start(eventName: String, eventId: String, quickDrinks: [SipTrackActivityAttributes.QuickDrink]) {
        let info = ActivityAuthorizationInfo()
        // Switched off for the app in Settings: nothing to show the night on.
        guard info.areActivitiesEnabled else { return }
        end()

        let attrs = SipTrackActivityAttributes(eventName: eventName)
        // A night starts at zero: its stage's name and colour come from the stage itself, as
        // every later update's do, so the lock screen never shows a colour the app doesn't.
        let sober = IntoxicationStage.stage(for: 0)
        let state = SipTrackActivityAttributes.ContentState(
            bac: 0, drinkCount: 0, stageName: sober.name, stageColorHex: sober.colorHex,
            elapsedMinutes: 0, eventId: eventId, quickDrinks: quickDrinks,
            startedAt: Date(), updatedAt: Date()
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
        do {
            do {
                activity = try Activity.request(attributes: attrs, content: content, pushType: .token)
                if let activity { observePushToken(activity) }
            } catch {
                // No push entitlement in this build: still show the lock screen,
                // it just updates only when the app runs.
                activity = try Activity.request(attributes: attrs, content: content, pushType: nil)
            }
        } catch {
            NSLog("Could not start the Live Activity: %@", error.localizedDescription)
        }
    }

    /// Whether a card could be up and none is: the app may show them and the lock screen has none.
    var needsCard: Bool { ActivityAuthorizationInfo().areActivitiesEnabled && currentActivity() == nil }

    /// The running activity. After the app is killed and relaunched the stored
    /// reference is gone while the activity is still on the lock screen, so it is
    /// re-attached from the system list; without this every update after a
    /// relaunch was dropped and the lock screen froze.
    private func currentActivity() -> Activity<SipTrackActivityAttributes>? {
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            return activity
        }
        activity = Activity<SipTrackActivityAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
        if let activity { observePushToken(activity) }
        return activity
    }

    /// Shows the night on the lock screen. Its `pushSamples`, the projected curve from now on,
    /// come only when it has changed (a drink, food or a profile edit); nil keeps the one sent.
    func update(_ night: LockScreenNight) {
        guard let activity = currentActivity() else { return }
        let state = SipTrackActivityAttributes.ContentState(
            bac: night.bac, drinkCount: night.drinkCount, stageName: night.stage.name,
            stageColorHex: night.stage.colorHex, elapsedMinutes: night.elapsedMinutes,
            eventId: activity.content.state.eventId, quickDrinks: night.quickDrinks,
            safeToDriveAt: night.safeToDriveAt, soberAt: night.soberAt,
            startedAt: night.startedAt, updatedAt: Date(),
            hydrationBalance: night.hydrationBalance,
            currentDrinkName: night.currentDrink?.name,
            currentDrinkSymbol: night.currentDrink?.symbol,
            currentDrinkStartedAt: night.currentDrink?.startedAt,
            currentDrinkMinutes: night.currentDrink?.minutes,
            actionText: action.text, photoNudgeUntil: night.photoNudgeUntil
        )
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.goodFor))
        if let alert = pendingAlert {
            // An alert update lights the screen and plays the notification
            // feedback (a vibration in silent mode): the confirmation that a tap
            // on the lock screen logged something, since a background launch
            // cannot drive the haptic engine.
            pendingAlert = nil
            let body = String(localized: "BAC \(BACFormat.percent(night.bac))")
            let config = AlertConfiguration(title: LocalizedStringResource(stringLiteral: alert),
                                            body: LocalizedStringResource(stringLiteral: body), sound: .default)
            pendingUpdate = Task { await activity.update(content, alertConfiguration: config) }
        } else {
            pendingUpdate = Task { await activity.update(content) }
        }
        lastTemplate = state
        if let pushSamples = night.pushSamples {
            lastSamples = pushSamples
            syncPush()
        } else if pushToken != nil,
                  pushToken != syncedToken || Self.contentKey(state) != syncedContentKey {
            syncPush()
        }
    }

    /// Takes the "added" message off the card, keeping everything else, unless a newer tap's
    /// is up. The card is read once the update under way is on it, never as it was before.
    func clearAction() async {
        action.done()
        await pendingUpdate?.value
        guard action.text == nil, let activity = currentActivity() else { return }
        var state = activity.content.state
        guard state.actionText != nil else { return }
        state.actionText = nil
        await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.goodFor)))
    }

    /// Waits until the last update is on the card. Never waits for the server.
    func waitForCard() async { await pendingUpdate?.value }

    /// Waits until the push server has the last state, asking twice: with the phone locked
    /// nothing else tries again, and its next push would put the old count back on the card.
    func finishSync() async { await syncs.finish() }

    private func observePushToken(_ activity: Activity<SipTrackActivityAttributes>) {
        guard observedTokenFor != activity.id else { return }
        observedTokenFor = activity.id
        if let data = activity.pushToken { pushToken = Self.hex(data) }
        tokenWatch?.cancel()
        tokenWatch = Task { [weak self] in
            for await data in activity.pushTokenUpdates {
                guard let self else { return }
                let token = Self.hex(data)
                guard token != self.pushToken || self.syncedToken != token else { continue }
                self.pushToken = token
                self.syncPush()
            }
        }
    }

    private func syncPush() {
        guard let token = pushToken, var template = lastTemplate else { return }
        template.actionText = nil
        guard let templateJSON = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(template))
        else { return }
        let samples = lastSamples
        // Recorded now, not on success, so the 10 s tick doesn't fire a second
        // sync while this one is in flight; a failure clears it to retry.
        let key = Self.contentKey(template)
        syncedContentKey = key
        syncs.send { [weak self] in
            let ok = await FirebaseManager.shared
                .syncLiveActivity(token: token, template: templateJSON, samples: samples)
            if ok {
                self?.syncedToken = token
                // Cleared if this is the second try.
                if self?.syncedContentKey == nil { self?.syncedContentKey = key }
            } else if self?.syncedContentKey == key {
                self?.syncedContentKey = nil
            }
            return ok
        }
    }

    private func stopPush() {
        let wasSynced = syncedToken != nil || !lastSamples.isEmpty
        (lastSamples, lastTemplate, syncedToken, syncedContentKey) = ([], nil, nil, nil)
        guard wasSynced else { return }
        syncs.send {
            await FirebaseManager.shared.syncLiveActivity(token: nil, template: nil, samples: [])
        }
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    func end() {
        // End every SipTrack activity, including one left over from before a
        // relaunch that this instance never held a reference to.
        for a in Activity<SipTrackActivityAttributes>.activities {
            let gone = ActivityContent(state: a.content.state, staleDate: nil)
            Task { await a.end(gone, dismissalPolicy: .immediate) }
        }
        self.activity = nil
        tokenWatch?.cancel()
        (pushToken, observedTokenFor, tokenWatch) = (nil, nil, nil)
        stopPush()
    }
}
