import Foundation
import FirebaseFirestore

/// Where the oldest version allowed to keep running is set: by hand, in Firestore.
protocol RequiredUpdateService {
    /// `app_config/ios`, field `minimum_version` (e.g. "1.0.33"). nil when the doc or the
    /// field is missing or isn't text.
    func minimumVersion() async throws -> String?
}

/// `RequiredUpdateService` over Firestore.
struct FirestoreRequiredUpdateService: RequiredUpdateService {
    /// Nonisolated, so `RequiredUpdate.check` can take it as a default argument.
    nonisolated init() {}

    func minimumVersion() async throws -> String? {
        #if DEBUG
        if DemoWorld.isOn { return nil }
        #endif
        let snapshot = try await Firestore.firestore().collection("app_config").document("ios").getDocument()
        return snapshot.get("minimum_version") as? String
    }
}
