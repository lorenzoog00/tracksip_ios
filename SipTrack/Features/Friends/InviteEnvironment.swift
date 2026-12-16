import Foundation
import Observation

/// What inviting someone needs from the phone, outside this feature: whether WhatsApp is
/// installed, whether this phone can send texts, opening a link in another app, and the
/// clipboard. `AppContainer` builds the real one, since asking the system is its job; a
/// test or a picture of the screen passes its own.
@MainActor
@Observable
final class InviteEnvironment {
    let canOpenWhatsApp: () -> Bool
    let canSendText: () -> Bool
    /// Opens a link in another app. True once it opened.
    let open: (URL) async -> Bool
    /// Puts a text on the clipboard.
    let copy: (String) -> Void

    init(canOpenWhatsApp: @escaping () -> Bool, canSendText: @escaping () -> Bool,
         open: @escaping (URL) async -> Bool, copy: @escaping (String) -> Void) {
        self.canOpenWhatsApp = canOpenWhatsApp
        self.canSendText = canSendText
        self.open = open
        self.copy = copy
    }

    /// The invite text goes out in Spanish on a phone set to Spanish, as it always has.
    static var writesSpanish: Bool {
        Locale.preferredLanguages.first?.hasPrefix("es") ?? false
    }
}
