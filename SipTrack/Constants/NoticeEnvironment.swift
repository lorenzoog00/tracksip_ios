import SwiftUI

extension Notice {
    /// A failure that has no place on the screen: what failed, why, and OK.
    static func failure(_ title: String, message: String) -> Notice {
        Notice(icon: "exclamationmark.triangle.fill", tone: .danger, title: title, message: message,
               actions: [NoticeAction("OK")])
    }
}

extension NoticeCenter {
    /// Shows `Notice.failure`. The default of a store that is made outside any view, and so
    /// can't read `showNotice` from the environment (`ThreadStore`).
    static func showFailure(_ title: String, message: String) {
        shared.show(.failure(title, message: message))
    }
}

private nonisolated struct ShowNoticeKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (Notice) -> Void = { NoticeCenter.shared.show($0) }
}

private nonisolated struct ShowToastKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (Toast) -> Void = { ToastCenter.shared.show($0) }
}

extension EnvironmentValues {
    /// Puts a notice over the screen (`NoticeCenter`). A screen in `Features/` reads this
    /// rather than the singleton; a test can put its own in its place.
    nonisolated var showNotice: @MainActor @Sendable (Notice) -> Void {
        get { self[ShowNoticeKey.self] }
        set { self[ShowNoticeKey.self] = newValue }
    }

    /// Puts a toast along the bottom of the screen (`ToastCenter`), for as long as toasts stay.
    nonisolated var showToast: @MainActor @Sendable (Toast) -> Void {
        get { self[ShowToastKey.self] }
        set { self[ShowToastKey.self] = newValue }
    }
}
