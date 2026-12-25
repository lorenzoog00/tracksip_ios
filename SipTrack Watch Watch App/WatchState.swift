import Foundation
import SwiftUI
import Combine
import WatchConnectivity
import WatchKit

/// One drink the Watch can log, as the iPhone lists it.
typealias WatchDrinkType = WatchLink.DrinkChoice

/// The night as the iPhone last sent it. Every tap goes to the iPhone, which answers with
/// the new state; nothing is counted here before the iPhone has it.
@MainActor
final class WatchState: NSObject, ObservableObject {

    static let shared = WatchState()

    @Published private(set) var snapshot = WatchLink.Snapshot.empty
    /// The BAC now, read off the night's projected curve every half minute.
    @Published private(set) var currentBAC = 0.0
    /// Nil until the session has started: before that the Watch cannot know.
    @Published private(set) var isPhoneReachable: Bool?
    /// The tap the iPhone has not answered yet. One at a time.
    @Published private(set) var sending: WatchLink.Request?

    /// How every change on the Watch comes in: the short fade the app has as `DSMotion.fade`,
    /// which this target does not compile. A view that moves something with it drops the move
    /// under Reduce Motion.
    static let change = Animation.easeOut(duration: 0.2)

    private var tick: AnyCancellable?

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var isSending: Bool { sending != nil }
    var hasActiveEvent: Bool { snapshot.night != nil }
    var eventName: String { snapshot.night?.name ?? String(localized: "Night Out") }
    var drinkCount: Int { snapshot.night?.drinkCount ?? 0 }
    var drinkTypes: [WatchDrinkType] { snapshot.drinkTypes }

    /// The app's stage for the BAC on show, so the Watch names and colours it as the phone does.
    var stage: IntoxicationStage { IntoxicationStage.stage(for: currentBAC) }

    // MARK: - Actions

    func startEvent() {
        guard !hasActiveEvent else { return }
        act(.startNight)
    }

    /// `onCounted` runs once the iPhone has the drink, and never for one that was not logged.
    func addDrink(drinkTypeId: String, onCounted: @escaping @MainActor () -> Void) {
        act(.addDrink(typeId: drinkTypeId), onCounted: onCounted)
    }

    /// `onCounted` runs once the iPhone has the glass.
    func addWater(onCounted: @escaping @MainActor () -> Void) {
        act(.addWater, onCounted: onCounted)
    }

    func endEvent() {
        guard let id = snapshot.night?.id else { return }
        act(.endNight(id: id))
    }

    // MARK: - Sending

    /// Sends a tap and shows the iPhone's answer, with at most one buzz, once it is known
    /// whether the tap counted. With the iPhone out of reach, or no answer, it is the failure one.
    private func act(_ request: WatchLink.Request, onCounted: @escaping @MainActor () -> Void = {}) {
        // A second tap before the buttons redraw as disabled sends nothing.
        guard !isSending else { return }
        guard WCSession.default.isReachable else {
            WKInterfaceDevice.current().play(.failure)
            return
        }
        // Kept from before the tap: the iPhone may push the new night ahead of its answer.
        let before = snapshot.night
        withAnimation(Self.change) { self.sending = request }
        send(request) { answer in
            var counted = false
            if let answer { counted = Self.counted(request, before: before, after: answer.night) }
            withAnimation(Self.change) {
                self.sending = nil
                if let answer { self.apply(answer) }
                if counted { onCounted() }
            }
            if !counted {
                WKInterfaceDevice.current().play(.failure)
            } else if let haptic = Self.haptic(for: request) {
                WKInterfaceDevice.current().play(haptic)
            }
        }
    }

    /// Asks for the night as it is now. Nobody tapped, so it is silent whatever comes of it.
    private func requestState() {
        guard WCSession.default.isReachable else { return }
        send(.requestState) { answer in
            if let answer { self.apply(answer) }
        }
    }

    /// `completion` gets the iPhone's answer, or nil when none came.
    private func send(_ request: WatchLink.Request,
                      completion: @escaping @MainActor (WatchLink.Snapshot?) -> Void) {
        WCSession.default.sendMessage(WatchLink.message(request), replyHandler: { reply in
            let snapshot = WatchLink.read(WatchLink.Snapshot.self, from: reply)
            Task { @MainActor in completion(snapshot) }
        }, errorHandler: { _ in
            Task { @MainActor in completion(nil) }
        })
    }

    /// Whether the night in the answer shows what was asked: the iPhone also answers when it
    /// did nothing, as with no night running or nobody signed in.
    private static func counted(_ request: WatchLink.Request, before: WatchLink.Night?,
                                after: WatchLink.Night?) -> Bool {
        switch request {
        case .requestState: return true
        case .startNight, .addWater: return after != nil
        case .addDrink:
            // The iPhone may be on a newer night than the Watch showed: that one counts from zero.
            let shown = after?.id == before?.id ? before?.drinkCount ?? 0 : 0
            return (after?.drinkCount ?? 0) > shown
        case .endNight(let id): return after?.id != id
        }
    }

    /// The buzz for a tap that counted. None for the end of a night: a locked iPhone that has
    /// not read its files yet also answers with no night, so the answer does not prove it ended.
    private static func haptic(for request: WatchLink.Request) -> WKHapticType? {
        switch request {
        case .startNight: return .start
        case .endNight: return nil
        case .requestState, .addDrink, .addWater: return .success
        }
    }

    // MARK: - The night

    private func apply(_ snapshot: WatchLink.Snapshot) {
        withAnimation(Self.change) {
            self.snapshot = snapshot
            self.updateBAC()
        }
        if snapshot.night == nil {
            tick = nil
        } else if tick == nil {
            tick = Timer.publish(every: 30, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in self?.updateBAC() }
        }
    }

    private func updateBAC() {
        let bac = max(0, snapshot.night?.bac(at: Date()) ?? 0)
        withAnimation(Self.change) { self.currentBAC = bac }
    }

    private func reachabilityChanged() {
        withAnimation(Self.change) { self.isPhoneReachable = WCSession.default.isReachable }
        requestState()
    }
}

extension WatchState: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        // The last night the iPhone pushed, so a running one shows before the iPhone answers,
        // or with it out of reach.
        let last = WatchLink.read(WatchLink.Snapshot.self, from: session.receivedApplicationContext)
        Task { @MainActor in
            if let last { apply(last) }
            reachabilityChanged()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in reachabilityChanged() }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext context: [String: Any]) {
        guard let snapshot = WatchLink.read(WatchLink.Snapshot.self, from: context) else { return }
        Task { @MainActor in apply(snapshot) }
    }
}
