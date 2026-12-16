import Foundation

extension AppState {
    /// nil means the caller didn't choose (Watch, intents): use the profile default.
    nonisolated static func resolveIncognito(_ explicit: Bool?, profileDefault: Bool) -> Bool {
        explicit ?? profileDefault
    }
}
