import Foundation
import Observation

/// What Settings needs from the app outside its pages: asking iOS for notifications, a
/// notice over the screen, and the clipboard. `AppContainer` builds the real one; a test or
/// a picture of a page passes `inert`.
@MainActor
@Observable
final class SettingsEnvironment {
    /// Asks iOS to allow notifications when it never was, and registers for pushes once
    /// they are allowed. True when they are.
    let requestNotifications: () async -> Bool
    /// A notice over the screen: a question before something permanent, or why it failed.
    let showNotice: (Notice) -> Void
    /// Puts a text on the clipboard and says so.
    let copy: (String) -> Void

    init(requestNotifications: @escaping () async -> Bool, showNotice: @escaping (Notice) -> Void,
         copy: @escaping (String) -> Void) {
        self.requestNotifications = requestNotifications
        self.showNotice = showNotice
        self.copy = copy
    }

    /// Does nothing, for drawing a page.
    static var inert: SettingsEnvironment {
        SettingsEnvironment(requestNotifications: { false }, showNotice: { _ in }, copy: { _ in })
    }

    /// A failure that has no place on the page.
    func showFailure(_ title: String, message: String) {
        showNotice(Notice(icon: "exclamationmark.triangle.fill", tone: .danger, title: title,
                          message: message, actions: [NoticeAction("OK")]))
    }
}
