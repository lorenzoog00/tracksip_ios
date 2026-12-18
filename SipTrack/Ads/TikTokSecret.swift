import Foundation
import FirebaseCore
import FirebaseAppCheck

/// Where the TikTok App Secret comes from.
///
/// The repo is public, so the secret is not in the build: the `getClientConfig`
/// callable hands it over, to installs App Check vouches for and before anyone
/// signs in. The first launch asks for it; later launches start from the saved
/// copy and refresh it, so a rotated secret reaches the app without a release.
enum TikTokSecret {
    nonisolated static let cacheKey = "ads.tiktokAppSecret"

    /// The secret an earlier launch saved.
    nonisolated static func cached(in defaults: UserDefaults = .standard) -> String? {
        guard let secret = defaults.string(forKey: cacheKey), !secret.isEmpty else { return nil }
        return secret
    }

    nonisolated static func save(_ secret: String, in defaults: UserDefaults = .standard) {
        defaults.set(secret, forKey: cacheKey)
    }

    /// The secret in a `getClientConfig` answer. Nil for anything else: an error
    /// envelope, the HTML page of a function that is not deployed, or an empty
    /// value, which is how the backend says the secret is not set.
    nonisolated static func parse(_ body: Data) -> String? {
        guard let envelope = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let result = (envelope["result"] ?? envelope["data"]) as? [String: Any],
              let secret = result["tiktokAppSecret"] as? String else { return nil }
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The call to `getClientConfig`. It carries App Check and no sign-in.
    nonisolated static func request(project: String, appCheckToken: String) -> URLRequest? {
        guard let url = URL(string: "https://us-central1-\(project).cloudfunctions.net/getClientConfig") else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(appCheckToken, forHTTPHeaderField: "X-Firebase-AppCheck")
        request.httpBody = Data(#"{"data":{}}"#.utf8)
        return request
    }

    /// Asks once. Nil on any failure: TikTok staying off is never worth an error.
    static func fetchOnce() async -> String? {
        guard let project = FirebaseApp.app()?.options.projectID,
              let token = try? await AppCheck.appCheck().token(forcingRefresh: false).token,
              let request = request(project: project, appCheckToken: token),
              let answer = try? await URLSession.shared.data(for: request) else { return nil }
        return parse(answer.0)
    }

    /// Seconds to wait before each further try. App Attest and the network are
    /// often not ready in the first moments of a first launch.
    nonisolated static let retryDelays: [Double] = [5, 30]

    /// Asks until an answer comes or the tries run out.
    static func fetch(
        retryingAfter delays: [Double] = TikTokSecret.retryDelays,
        attempt: () async -> String? = { await TikTokSecret.fetchOnce() },
        wait: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) async -> String? {
        if let secret = await attempt() { return secret }
        for delay in delays {
            await wait(delay)
            if let secret = await attempt() { return secret }
        }
        return nil
    }
}
