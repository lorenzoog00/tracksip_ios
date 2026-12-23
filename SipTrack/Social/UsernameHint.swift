import Foundation

/// The live line under the username field, mirroring the server's rules (`FriendLink.isValid`).
nonisolated enum UsernameHint {
    /// What the line says, and whether it names something to fix (drawn in red).
    static func line(for name: String) -> (text: String, isProblem: Bool) {
        if name.isEmpty { return (String(localized: "3-20 characters: lowercase letters, numbers, . and _"), false) }
        if name.count < 3 { return (String(localized: "Too short. Use at least 3 characters."), true) }
        if name.count > 20 { return (String(localized: "Too long. Use at most 20 characters."), true) }
        if !FriendLink.isValid(name) { return (String(localized: "Only lowercase letters, numbers, . and _ are allowed."), true) }
        return (String(localized: "Looks good."), false)
    }
}
