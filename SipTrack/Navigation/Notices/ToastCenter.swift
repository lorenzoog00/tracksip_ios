import Combine
import SwiftUI

// A toast has a centre of its own, so a toast never replaces a notice (a safety warning
// above all) and a notice never replaces a toast. Toasts draw in a window of their own over
// the app's (`ToastWindow`), so one shows over any sheet or cover; no toast draws while a
// notice is up (`ToastLayering`), so a notice always covers one.

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    private init() {
        noticeWatch = NoticeCenter.shared.$current
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] up in
                self?.noticeUp = up
                self?.publishDrawn()
            }
    }

    /// The toast on screen: the one up, unless a notice or the update wall covers it.
    @Published private(set) var current: Toast?
    /// The app has a sheet or a cover up under the toast: it draws without its button and
    /// takes no touches (`ToastTouches`). Watched only while a toast is drawn.
    @Published private(set) var overPresentation = false
    private var presentationWatch: Task<Void, Never>?
    /// How far up the toast sits: above the bar of the screen on top, if it has one.
    @Published private(set) var bottomInset: CGFloat = 0
    /// The toast up, drawn or not.
    private var up: Toast?
    private var noticeUp = false
    private var walled = false
    private var noticeWatch: AnyCancellable?
    private var queue = ToastQueue()
    private var insets = ToastInsets()
    private var expiry: Task<Void, Never>?
    /// Claims whose screens have left, each waiting to go (`release`).
    private var releases: [String: Task<Void, Never>] = [:]

    /// A screen with a bar `height` tall along the bottom is on screen (`raisesToasts`).
    func raise(_ key: String, by height: CGFloat) {
        cancelRelease(key)
        insets.raise(key, by: height)
        publishInset()
    }

    /// That screen has gone.
    func lower(_ key: String) {
        cancelRelease(key)
        insets.lower(key)
        publishInset()
    }

    /// That screen has left the screen, which a full-screen cover going over it counts as.
    /// Its claim stays while a night camera is on screen and a moment after
    /// (`ScreenClaimRelease`), so the toast a shot brings up as the camera closes is already
    /// above the bar; the screen coming back claims again, and one that really went gives
    /// the claim up then.
    func release(_ key: String) {
        cancelRelease(key)
        let leftAt = Date()
        releases[key] = Task { @MainActor [weak self] in
            var release = ScreenClaimRelease(leftAt: leftAt, grace: ScreenClaimRelease.toastGrace)
            while !release.isOver(cameraShowing: NightCameraPresence.isShowing, now: Date()) {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.releases[key] = nil
            self.insets.lower(key)
            self.publishInset()
        }
    }

    private func cancelRelease(_ key: String) {
        releases[key]?.cancel()
        releases[key] = nil
    }

    private func publishInset() {
        let bottom = insets.bottom
        if bottom != bottomInset { bottomInset = bottom }
    }

    /// Puts `toast` up for `seconds` (longer while VoiceOver runs), in place of any toast
    /// already up, and has VoiceOver say it.
    func show(_ toast: Toast, for seconds: TimeInterval = Toast.defaultSeconds) {
        let duration = ToastQueue.duration(seconds, voiceOverRunning: UIAccessibility.isVoiceOverRunning)
        queue.show(toast.id, duration: duration, now: Date())
        up = toast
        publishDrawn()
        // Queued behind what VoiceOver is already saying, such as the screen a closing
        // camera lands on, rather than cutting it off. Over a sheet or the camera the toast
        // has no button, so its button isn't named either.
        let spoken = ToastWindow.appIsPresenting ? toast.withoutAction().spokenText : toast.spokenText
        UIAccessibility.post(
            notification: .announcement,
            argument: NSAttributedString(
                string: spoken,
                attributes: [.accessibilitySpeechQueueAnnouncement: true]
            )
        )
    }

    /// Takes toast `id` down, if it is still the one up.
    func dismiss(_ id: UUID) {
        queue.dismiss(id)
        publish()
    }

    /// Takes down whatever toast is up (signing out).
    func dismissAll() {
        if let id = queue.current?.id { queue.dismiss(id) }
        publish()
    }

    /// The update wall is up, or has gone (RootView). No toast draws over it.
    func setWalled(_ walled: Bool) {
        self.walled = walled
        publishDrawn()
    }

    /// The toast's button: the toast goes first, then the handler runs.
    func run(_ action: ToastAction, of id: UUID) {
        dismiss(id)
        action.handler()
    }

    /// VoiceOver focus came onto toast `id`, or left it.
    func setFocused(_ focused: Bool, on id: UUID) {
        if focused {
            queue.focus(id)
        } else {
            queue.unfocus(id, now: Date())
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard let expiresAt = queue.current?.expiresAt else { return }
        expiry = Task { @MainActor [weak self] in
            let wait = expiresAt.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
            }
            guard !Task.isCancelled, let self else { return }
            if self.queue.expire(now: Date()) {
                self.publish()
            } else {
                // Woke a moment early: wait out the rest.
                self.scheduleExpiry()
            }
        }
    }

    private func publish() {
        if queue.current == nil { up = nil }
        publishDrawn()
    }

    /// Puts on screen the toast that draws now (`ToastLayering`), its time running only while
    /// it does. The window comes up first, so a toast comes in on a window already on screen.
    private func publishDrawn() {
        let draws = ToastLayering.draws(noticeUp: noticeUp, walled: walled)
        queue.setDrawn(draws, now: Date())
        scheduleExpiry()
        let drawn = draws ? up : nil
        guard drawn?.id != current?.id else { return }
        ToastWindow.setDrawing(drawn != nil)
        // Known before the toast's first frame, so one raised over a sheet or the camera
        // never shows its Undo, even for a frame.
        if drawn != nil {
            let presenting = ToastWindow.appIsPresenting
            if overPresentation != presenting { overPresentation = presenting }
        }
        current = drawn
        watchPresentation(drawn != nil)
    }

    /// While a toast is drawn, follows whether the app has a sheet or a cover up, a few
    /// times a second: the camera opening over a "Posted · Undo" takes its button away.
    private func watchPresentation(_ on: Bool) {
        presentationWatch?.cancel()
        presentationWatch = nil
        guard on else {
            if overPresentation { overPresentation = false }
            return
        }
        presentationWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let presenting = ToastWindow.appIsPresenting
                if let self, self.overPresentation != presenting {
                    self.overPresentation = presenting
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}
