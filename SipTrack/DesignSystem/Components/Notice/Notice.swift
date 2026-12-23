import SwiftUI

// A notice replaces `.alert` and `.confirmationDialog`: the system's are grey system-font
// boxes, and each is a presented UIKit controller, so a button in one cannot open a sheet
// until it has finished dismissing (what broke the Google re-authentication of account
// deletion). A notice is drawn inside SwiftUI and presents nothing. A toast is its light
// cousin: one line at the bottom, like "Posted" with Undo, that dims and blocks nothing
// and goes by itself. `NoticeCenter` and `ToastCenter` put them on screen.

struct NoticeAction: Identifiable {
    enum Kind {
        /// The brand's amber, filled. One per notice.
        case primary
        /// Red. For anything that destroys something.
        case destructive
        /// Text only. The way out.
        case quiet
    }

    let id = UUID()
    let title: String
    let kind: Kind
    /// Receives what was typed into the notice's field, or "" when it has none.
    let handler: (String) -> Void

    init(_ title: String, kind: Kind = .primary, handler: @escaping () -> Void = {}) {
        self.init(title, kind: kind, input: { _ in handler() })
    }

    init(_ title: String, kind: Kind = .primary, input handler: @escaping (String) -> Void) {
        self.title = title
        self.kind = kind
        self.handler = handler
    }
}

struct NoticeField {
    let placeholder: String
    let isSecure: Bool
    let keyboardType: UIKeyboardType
    let isValid: (String) -> Bool

    init(
        placeholder: String, isSecure: Bool = true, keyboardType: UIKeyboardType = .default,
        isValid: @escaping (String) -> Bool = { _ in true }
    ) {
        self.placeholder = placeholder
        self.isSecure = isSecure
        self.keyboardType = keyboardType
        self.isValid = isValid
    }
}

struct Notice: Identifiable {
    enum Tone {
        case accent, danger, water, success

        var color: Color {
            switch self {
            case .accent: DSColor.accent
            case .danger: DSColor.danger
            case .water: DSColor.water
            case .success: DSColor.success
            }
        }
    }

    let id = UUID()
    let icon: String
    let tone: Tone
    let title: String
    let message: String?
    let field: NoticeField?
    let actions: [NoticeAction]

    init(icon: String, tone: Tone = .accent, title: String, message: String? = nil,
         field: NoticeField? = nil, actions: [NoticeAction]) {
        self.icon = icon
        self.tone = tone
        self.title = title
        self.message = message
        self.field = field
        self.actions = actions
    }

    /// A failure that has no place on the screen: what failed, why, and OK.
    static func failure(_ title: String, message: String) -> Notice {
        Notice(icon: "exclamationmark.triangle.fill", tone: .danger, title: title, message: message,
               actions: [NoticeAction(String(localized: "OK"))])
    }
}

/// A toast's one button, like "Undo".
struct ToastAction {
    let title: String
    let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.title = title
        self.handler = handler
    }
}

struct Toast: Identifiable {
    /// How long a toast stays up unless it is told otherwise.
    nonisolated static let defaultSeconds: TimeInterval = 5

    let id: UUID
    let icon: String
    let tone: Notice.Tone
    let message: String
    let action: ToastAction?

    init(id: UUID = UUID(), icon: String, tone: Notice.Tone = .accent, message: String,
         action: ToastAction? = nil) {
        self.id = id
        self.icon = icon
        self.tone = tone
        self.message = message
        self.action = action
    }

    /// The same toast, same id, without its button: what draws over a sheet or a cover,
    /// where a tap meant for the screen under it must never land on Undo.
    func withoutAction() -> Toast {
        Toast(id: id, icon: icon, tone: tone, message: message, action: nil)
    }

    /// What VoiceOver says as the toast goes up. Its button is named, since VoiceOver
    /// focus stays where it was: "Posted. Undo is at the bottom of the screen."
    var spokenText: String {
        guard let action else { return message }
        let sentence = message.hasSuffix(".") ? message : message + "."
        return String(localized: "\(sentence) \(action.title) is at the bottom of the screen.")
    }
}
