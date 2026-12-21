import Combine
import Foundation

/// Who is signed in, for a store that runs while an account is and stops at sign-out.
@MainActor
protocol AccountWatching {
    /// Calls `handler` on the main run loop with the signed-in uid, first with today's and
    /// then at every sign-in and sign-out (nil signed out), until the cancellable goes.
    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable
}

extension FirebaseManager {
    /// `AccountWatching` over `isSignedIn`: at each change, the account signed in by then.
    func watchAccount(_ handler: @escaping (String?) -> Void) -> AnyCancellable {
        $isSignedIn
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] signedIn in
                handler(signedIn ? self?.currentUserId() : nil)
            }
    }
}
