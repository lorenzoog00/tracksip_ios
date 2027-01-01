import Combine
import Foundation
import UIKit

/// The centre's New Night sheet or camera, from presenting until fully gone, so screens
/// elsewhere can wait for it (Social's tapped activity push, friend link and phone prompt),
/// and a way to close them when something arrives that must show (`closeAll`). One for the
/// app, made by `AppContainer`.
@MainActor
final class AppTabBarCovers: ObservableObject {
    /// Up, or still on its way down.
    @Published private(set) var up = false
    /// Bumped by `closeAll`; the host closes its sheet and camera on each.
    @Published private(set) var closeRequests = 0

    func report(up: Bool) {
        if self.up != up { self.up = up }
    }

    func closeAll() {
        closeRequests &+= 1
    }
}

/// Whether a screen on screen has hidden the bar (`hidesAppTabBar`). One for the app, made by
/// `AppContainer`; the screens reach it through `AppTabBarClaimer`.
@MainActor
final class AppTabBarVisibility: ObservableObject {
    @Published private(set) var hiddenByScreen = false
    private var claims = AppTabBarClaims()
    /// Claims whose screens have left, each waiting to go (`leave`).
    private var releases: [String: Task<Void, Never>] = [:]
    private let clock: any Clock<Duration>
    private let now: () -> Date
    /// A night camera is on screen (`NightCameraPresence`): it holds a claim that has left.
    private let cameraShowing: () -> Bool

    init(clock: any Clock<Duration> = ContinuousClock(), now: @escaping () -> Date = { Date() },
         cameraShowing: @escaping () -> Bool = { NightCameraPresence.isShowing }) {
        self.clock = clock
        self.now = now
        self.cameraShowing = cameraShowing
    }

    /// What `hidesAppTabBar` calls.
    var claimer: AppTabBarClaimer {
        AppTabBarClaimer(hide: { [weak self] in self?.hide($0) }, show: { [weak self] in self?.show($0) },
                         leave: { [weak self] in self?.leave($0) })
    }

    func hide(_ key: String) {
        cancelRelease(key)
        claims.hide(key)
        publish()
    }

    /// The screen is still there but no longer hides the bar.
    func show(_ key: String) {
        cancelRelease(key)
        claims.release(key)
        publish()
    }

    /// The screen has left the screen (`ScreenClaimRelease`): checked every tenth of a second.
    func leave(_ key: String) {
        cancelRelease(key)
        guard claims.holds(key) else { return }
        let leftAt = now()
        releases[key] = Task { @MainActor [weak self, clock] in
            var release = ScreenClaimRelease(leftAt: leftAt, grace: ScreenClaimRelease.tabBarGrace)
            while let self, !release.isOver(cameraShowing: self.cameraShowing(), now: self.now()) {
                try? await clock.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.releases[key] = nil
            self.claims.release(key)
            self.publish()
        }
    }

    private func cancelRelease(_ key: String) {
        releases[key]?.cancel()
        releases[key] = nil
    }

    private func publish() {
        let hidden = claims.hidesBar
        if hidden != hiddenByScreen { hiddenByScreen = hidden }
    }
}

/// What a screen that hides the bar calls (`hidesAppTabBar`). Does nothing outside the app's
/// tabs, as in a screenshot test; the root puts in `AppTabBarVisibility.claimer`.
struct AppTabBarClaimer: Sendable {
    var hide: @MainActor @Sendable (String) -> Void = { _ in }
    var show: @MainActor @Sendable (String) -> Void = { _ in }
    var leave: @MainActor @Sendable (String) -> Void = { _ in }
}

/// Whether the keyboard is up, from UIKit's will-show and will-hide, so the bar is gone
/// before the keyboard starts to rise. One for the app, made by `AppContainer`.
@MainActor
final class KeyboardPresence: ObservableObject {
    @Published private(set) var isUp = false
    private var watches: Set<AnyCancellable> = []

    init(center: NotificationCenter = .default) {
        center.publisher(for: UIResponder.keyboardWillShowNotification)
            .sink { [weak self] _ in self?.isUp = true }
            .store(in: &watches)
        center.publisher(for: UIResponder.keyboardWillHideNotification)
            .sink { [weak self] _ in self?.isUp = false }
            .store(in: &watches)
    }
}
