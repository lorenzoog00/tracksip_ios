import Foundation
import Testing
@testable import siptrack

@MainActor
struct TikTokSecretTests {
    @Test func readsTheSecretFromACallableAnswer() {
        let body = Data(#"{"result":{"tiktokAppSecret":" abc123\n"}}"#.utf8)
        #expect(TikTokSecret.parse(body) == "abc123")
    }

    @Test func anEmptySecretMeansNotSet() {
        #expect(TikTokSecret.parse(Data(#"{"result":{"tiktokAppSecret":""}}"#.utf8)) == nil)
        #expect(TikTokSecret.parse(Data(#"{"result":{}}"#.utf8)) == nil)
    }

    /// A function that is not deployed answers with an HTML page, and one that
    /// refuses App Check with an error envelope. Neither may read as a secret.
    @Test func anythingElseIsNotASecret() {
        #expect(TikTokSecret.parse(Data("<html>Page not found</html>".utf8)) == nil)
        let refused = Data(#"{"error":{"message":"Unauthenticated","status":"UNAUTHENTICATED"}}"#.utf8)
        #expect(TikTokSecret.parse(refused) == nil)
    }

    /// The call is made before sign-in, so App Check is all it carries.
    @Test func theRequestCarriesAppCheckAndNoSignIn() throws {
        let request = try #require(TikTokSecret.request(project: "demo-project", appCheckToken: "token-1"))
        #expect(request.url?.absoluteString == "https://us-central1-demo-project.cloudfunctions.net/getClientConfig")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-Firebase-AppCheck") == "token-1")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.httpBody == Data(#"{"data":{}}"#.utf8))
    }

    @Test func savesAndReadsBackTheSecret() throws {
        let suite = "TikTokSecretTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(TikTokSecret.cached(in: defaults) == nil)
        TikTokSecret.save("abc123", in: defaults)
        #expect(TikTokSecret.cached(in: defaults) == "abc123")
    }

    @Test func triesAgainAfterEachDelayUntilAnAnswerComes() async {
        var answers: [String?] = [nil, nil, "abc123"]
        var waits: [Double] = []
        let secret = await TikTokSecret.fetch(
            retryingAfter: [5, 30],
            attempt: { answers.removeFirst() },
            wait: { waits.append($0) }
        )
        #expect(secret == "abc123")
        #expect(waits == [5, 30])
    }

    @Test func givesUpWhenTheTriesRunOut() async {
        var tries = 0
        let secret = await TikTokSecret.fetch(
            retryingAfter: [5, 30],
            attempt: { tries += 1; return nil },
            wait: { _ in }
        )
        #expect(secret == nil)
        #expect(tries == 3)
    }

    @Test func doesNotWaitWhenTheFirstTryAnswers() async {
        var waits: [Double] = []
        let secret = await TikTokSecret.fetch(
            retryingAfter: [5, 30],
            attempt: { "abc123" },
            wait: { waits.append($0) }
        )
        #expect(secret == "abc123")
        #expect(waits.isEmpty)
    }

    /// App Check as the test sets it: a project, or none yet, and a token, or a refusal.
    private struct FixedAppCheck: AppCheckTokenProvider {
        var projectID: String?
        var vouches = true

        func token() async throws -> String {
            guard vouches else { throw URLError(.userAuthenticationRequired) }
            return "token-1"
        }
    }

    @Test func asksNothingBeforeFirebaseIsConfigured() async {
        #expect(await TikTokSecret.fetchOnce(appCheck: FixedAppCheck(projectID: nil)) == nil)
    }

    @Test func asksNothingWhenAppCheckRefuses() async {
        #expect(await TikTokSecret.fetchOnce(appCheck: FixedAppCheck(projectID: "demo-project", vouches: false)) == nil)
    }
}
