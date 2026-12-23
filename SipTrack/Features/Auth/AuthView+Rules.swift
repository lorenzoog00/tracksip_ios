import Foundation

/// The rules of the email forms, free of view state so the tests can reach them; the view
/// owns only the storage. Same shape as `FirebaseManager.isUsableSession`.
extension AuthView {
    /// Keyboards, password managers and pasted text all like to leave a space
    /// on the end of an address. Firebase rejects that as a malformed email and
    /// the user sees no reason why, so normalise before it ever goes out.
    nonisolated static func normalizedEmail(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Firebase will not accept a password under six characters, so say that
    /// up front rather than leaving a dead grey button and no explanation.
    nonisolated static let minimumPasswordLength = 6

    nonisolated static func canSubmit(
        email: String, password: String, name: String,
        isSignUp: Bool, isLoading: Bool
    ) -> Bool {
        guard !isLoading, !normalizedEmail(email).isEmpty else { return false }
        if isSignUp {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return password.count >= minimumPasswordLength
        }
        // Signing in only has to match what is already stored; holding an
        // existing user to today's minimum would lock them out of their account.
        return !password.isEmpty
    }

    /// Shown under the password field while signing up, so the disabled button
    /// is never a mystery.
    nonisolated static func passwordHint(password: String, isSignUp: Bool) -> String? {
        guard isSignUp, !password.isEmpty, password.count < minimumPasswordLength else { return nil }
        return String(localized: "Use at least \(minimumPasswordLength) characters.")
    }
}
