import Contacts
import Foundation

/// Whether the app may read the address book.
nonisolated enum ContactsAccess: Equatable, Sendable {
    /// Never asked: asking shows the system's prompt.
    case notDetermined
    /// Full or limited access.
    case allowed
    /// Refused, or not allowed on this phone.
    case denied
}

/// The address book: whether it may be read, asking to, and reading it.
@MainActor
protocol ContactsService {
    var access: ContactsAccess { get }
    /// Shows the system's prompt when access was never asked. True when granted.
    func requestAccess() async -> Bool
    /// Every contact with a valid number. Numbers saved without a country code are read as
    /// numbers of the country of `ownPhone` (E.164).
    func loadEntries(ownPhone: String) async throws -> [ContactEntry]
}

/// `ContactsService` over `CNContactStore` and `ContactPhones`.
struct SystemContactsService: ContactsService {
    var access: ContactsAccess {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: return .allowed
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    func requestAccess() async -> Bool {
        (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }

    /// Read off the main thread: enumeration blocks.
    func loadEntries(ownPhone: String) async throws -> [ContactEntry] {
        let region = PhoneNumbers.region(ofE164: ownPhone) ?? PhoneNumbers.defaultRegion
        return try await Task.detached(priority: .userInitiated) {
            try ContactPhones.load(defaultRegion: region)
        }.value
    }
}
