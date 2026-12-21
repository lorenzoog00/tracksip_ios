import Foundation
import FirebaseAppCheck
import FirebaseCore

/// What a call to one of our Cloud Functions made by hand, outside the Firebase SDK,
/// needs: the project it is deployed in and a token App Check vouches for.
nonisolated protocol AppCheckTokenProvider: Sendable {
    /// nil before Firebase is configured.
    var projectID: String? { get }
    /// Throws when App Check can't vouch for this installation.
    func token() async throws -> String
}

/// `AppCheckTokenProvider` over the configured Firebase app.
nonisolated struct FirebaseAppCheckTokenProvider: AppCheckTokenProvider {
    var projectID: String? { FirebaseApp.app()?.options.projectID }

    func token() async throws -> String {
        try await AppCheck.appCheck().token(forcingRefresh: false).token
    }
}
