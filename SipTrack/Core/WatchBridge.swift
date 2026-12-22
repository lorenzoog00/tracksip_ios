import Foundation
import WatchConnectivity

@MainActor
final class WatchBridge: NSObject, WCSessionDelegate {

    static let shared = WatchBridge()

    /// The night's stores and its changes. Set by `AppContainer`.
    weak var app: AppLifecycle?

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - Push state to Watch

    /// Sends the Watch the night as it is now. It keeps the latest, so a Watch that was
    /// away catches up when it wakes.
    func pushState() {
        guard WCSession.default.activationState == .activated,
              WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(WatchLink.message(snapshot()))
    }

    /// The night as the Watch shows it: its name, its drinks and its projected curve.
    func snapshot(now: Date = .now) -> WatchLink.Snapshot {
        guard let app else { return .empty }
        let drinkTypes = app.drinkCatalog.allDrinkTypes
        let choices = drinkTypes.prefix(16).map {
            WatchLink.DrinkChoice(id: $0.id, name: $0.name, icon: $0.sfSymbol, abv: $0.defaultAbv)
        }
        guard let event = app.nightStore.activeEvent else {
            return WatchLink.Snapshot(night: nil, drinkTypes: choices)
        }
        let profile = app.profileStore.userProfile
        let timeline = NightStats.timeline(app.nightStore.log(for: event), drinkTypes: drinkTypes, profile: profile)
        let curve = BACCalculator.lockScreenSchedule(timeline, from: now,
                                                     currentBAC: app.nightStore.currentBAC(for: event.id))
        let night = WatchLink.Night(
            id: event.id, name: event.displayName, drinkCount: app.nightStore.totalDrinks(for: event.id),
            curve: curve.map { WatchLink.Sample(date: $0.date, bac: $0.bac) }
        )
        return WatchLink.Snapshot(night: night, drinkTypes: choices)
    }

    // MARK: - Incoming messages from Watch

    nonisolated func session(_ session: WCSession,
                             didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let request = WatchLink.read(WatchLink.Request.self, from: message)
        Task { @MainActor in
            handle(request)
            replyHandler(WatchLink.message(snapshot()))
        }
    }

    /// A message sent without waiting for an answer still counts.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let request = WatchLink.read(WatchLink.Request.self, from: message)
        Task { @MainActor in
            handle(request)
            pushState()
        }
    }

    /// Does what the Watch asked. The night's own changes push the new state to the Watch.
    func handle(_ request: WatchLink.Request?) {
        guard let app, let request else { return }
        let activeId = app.nightStore.activeEvent?.id
        switch request {
        case .requestState:
            break
        case .startNight:
            // A night is already running (a double tap, or a second message before the
            // Watch saw the new state), or nobody is signed in: start nothing.
            if WatchBridge.mayStartNight(hasActiveNight: activeId != nil,
                                         signedInUid: FirebaseManager.shared.currentUserId()) {
                app.nightOps.createEvent(name: nil, drivingMode: false, bacLimit: nil)
            }
        case .addDrink(let typeId):
            guard let activeId, app.drinkCatalog.allDrinkTypes.contains(where: { $0.id == typeId }) else { return }
            app.nightOps.addDrink(eventId: activeId, drinkTypeId: typeId)
        case .addWater:
            guard let activeId else { return }
            app.nightOps.addWater(eventId: activeId)
        case .endNight(let id):
            // Only the night the Watch shows, and only while it is still running.
            guard id == activeId else { return }
            app.nightOps.endEvent(id)
        }
    }

    /// The Watch may start a night only with none running and someone signed in.
    nonisolated static func mayStartNight(hasActiveNight: Bool, signedInUid: String?) -> Bool {
        !hasActiveNight && signedInUid != nil
    }

    // MARK: - WCSessionDelegate boilerplate

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
}
