import Combine
import Foundation

/// The signed-in account. Only the slice Friends reads so far: the verified phone number
/// that finding friends from contacts needs. Phase 3 adds the rest.
@MainActor
protocol AuthService: AnyObject {
    /// The SMS-verified number of the account (E.164), nil without one.
    var phoneNumber: String? { get }
    /// Re-reads the account, so a number added, changed or removed on another phone shows
    /// here. A failure keeps the number already known.
    func refreshPhoneNumber() async
    /// Calls `handler` after each time the number is added, changed or removed, with
    /// `phoneNumber` already holding the new one. One listener: a second call replaces it.
    func onPhoneNumberChange(_ handler: @escaping () -> Void)
}

/// `AuthService` over `FirebaseManager`.
final class FirebaseAuthService: AuthService {
    private var subscription: AnyCancellable?

    var phoneNumber: String? { FirebaseManager.shared.phoneNumber }

    func refreshPhoneNumber() async {
        await FirebaseManager.shared.refreshPhoneNumber()
    }

    func onPhoneNumberChange(_ handler: @escaping () -> Void) {
        subscription = FirebaseManager.shared.$phoneNumber
            // Today's value comes first and is not a change. Set again to the same number
            // (every sign-in does) is not one either.
            .removeDuplicates()
            .dropFirst()
            // A published value arrives before the property holds it: wait for that.
            .receive(on: RunLoop.main)
            .sink { _ in handler() }
    }
}
