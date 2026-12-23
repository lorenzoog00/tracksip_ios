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
    @Published var isPhoneReachable = false
    @Published private(set) var isSending = false

    private var tick: AnyCancellable?

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var hasActiveEvent: Bool { snapshot.night != nil }
    var eventName: String { snapshot.night?.name ?? String(localized: "Night Out") }
    var drinkCount: Int { snapshot.night?.drinkCount ?? 0 }
    var drinkTypes: [WatchDrinkType] { snapshot.drinkTypes }

    /// The app's stage for the BAC on show, so the Watch names and colours it as the phone does.
    var stage: IntoxicationStage { IntoxicationStage.stage(for: currentBAC) }

    // MARK: - Actions

    func requestState() {
        send(.requestState)
    }

    func startEvent() {
        // A second tap before the button redraws as disabled sends nothing.
        guard !isSending, !hasActiveEvent else { return }
        send(.startNight)
    }

    func addDrink(drinkTypeId: String) {
        WKInterfaceDevice.current().play(.click)
        send(.addDrink(typeId: drinkTypeId))
    }

    func addWater() {
        WKInterfaceDevice.current().play(.click)
        send(.addWater)
    }

    func endEvent() {
        guard !isSending, let id = snapshot.night?.id else { return }
        send(.endNight(id: id))
    }

    // MARK: - Sending

    /// Sends a request and shows the iPhone's answer. With the iPhone out of reach, or no
    /// answer, the tap fails with a buzz rather than looking as if it counted.
    private func send(_ request: WatchLink.Request) {
        guard WCSession.default.isReachable else {
            WKInterfaceDevice.current().play(.failure)
            return
        }
        isSending = true
        WCSession.default.sendMessage(WatchLink.message(request), replyHandler: { reply in
            let snapshot = WatchLink.read(WatchLink.Snapshot.self, from: reply)
            Task { @MainActor in
                self.isSending = false
                if let snapshot { self.apply(snapshot) }
            }
        }, errorHandler: { _ in
            Task { @MainActor in
                self.isSending = false
                WKInterfaceDevice.current().play(.failure)
            }
        })
    }

    // MARK: - The night

    private func apply(_ snapshot: WatchLink.Snapshot) {
        self.snapshot = snapshot
        updateBAC()
        if snapshot.night == nil {
            tick = nil
        } else if tick == nil {
            tick = Timer.publish(every: 30, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in self?.updateBAC() }
        }
    }

    private func updateBAC() {
        currentBAC = max(0, snapshot.night?.bac(at: Date()) ?? 0)
    }
}

extension WatchState: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            isPhoneReachable = WCSession.default.isReachable
            requestState()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            isPhoneReachable = session.isReachable
            if session.isReachable { requestState() }
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext context: [String: Any]) {
        guard let snapshot = WatchLink.read(WatchLink.Snapshot.self, from: context) else { return }
        Task { @MainActor in apply(snapshot) }
    }
}
