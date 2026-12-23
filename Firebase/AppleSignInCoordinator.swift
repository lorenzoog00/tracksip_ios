import Foundation
import UIKit
import AuthenticationServices
import CryptoKit
import FirebaseAuth

@MainActor
final class AppleSignInCoordinator: NSObject {
    static let shared = AppleSignInCoordinator()

    private var currentNonce: String?
    private(set) var authorizationCode: String?
    private var continuation: CheckedContinuation<AuthCredential, Error>?

    /// Configures a request from SignInWithAppleButton's onRequest handler.
    func configure(request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonceString()
        currentNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)
    }

    /// Handles the result from SignInWithAppleButton's onCompletion handler.
    func handle(result: Result<ASAuthorization, Error>) throws -> AuthCredential {
        let auth = try result.get()
        guard let appleIDCredential = auth.credential as? ASAuthorizationAppleIDCredential else {
            throw NSError(domain: "AppleSignIn", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Unexpected credential type.")])
        }
        guard let nonce = currentNonce else {
            throw NSError(domain: "AppleSignIn", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Missing login nonce.")])
        }
        guard let tokenData = appleIDCredential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8) else {
            throw NSError(domain: "AppleSignIn", code: -3,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Unable to fetch identity token.")])
        }
        var fullName: PersonNameComponents? = appleIDCredential.fullName
        if let fn = fullName, (fn.givenName ?? "").isEmpty && (fn.familyName ?? "").isEmpty {
            fullName = nil
        }
        currentNonce = nil
        return OAuthProvider.appleCredential(withIDToken: idToken, rawNonce: nonce, fullName: fullName)
    }

    func signIn() async throws -> AuthCredential {
        // A second call used to overwrite a pending continuation, and the first
        // one then never resumed: the caller waited on Apple forever, with no
        // sheet and no error to show for it. Fail the old one before taking
        // its place.
        if let stranded = continuation {
            continuation = nil
            stranded.resume(throwing: NSError(
                domain: "AppleSignIn", code: -4,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "Sign in with Apple was restarted. Please try again.")]
            ))
        }
        authorizationCode = nil
        let nonce = Self.randomNonceString()
        currentNonce = nonce

        let provider = ASAuthorizationAppleIDProvider()
        let request = provider.createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            controller.performRequests()
        }
    }

    private static func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length
        while remaining > 0 {
            var randoms = [UInt8](repeating: 0, count: 16)
            let status = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
            if status != errSecSuccess {
                // SecRandomCopyBytes essentially never fails, but crashing the
                // app on the Sign in with Apple path is the wrong answer if it
                // ever does — and that is the path App Review takes. Swift's
                // SystemRandomNumberGenerator is cryptographically secure on
                // Apple platforms, so the nonce stays sound.
                var rng = SystemRandomNumberGenerator()
                for index in randoms.indices {
                    randoms[index] = UInt8.random(in: .min ... .max, using: &rng)
                }
            }
            for random in randoms where remaining > 0 {
                if random < charset.count {
                    result.append(charset[Int(random)])
                    remaining -= 1
                }
            }
        }
        return result
    }

    private static func sha256(_ input: String) -> String {
        let data = Data(input.utf8)
        let hash = SHA256.hash(data: data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

extension AppleSignInCoordinator: ASAuthorizationControllerDelegate {
    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithAuthorization authorization: ASAuthorization) {
        Task { @MainActor in
            guard let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                finish(.failure(NSError(domain: "AppleSignIn", code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: String(localized: "Unexpected credential type.")])))
                return
            }
            guard let nonce = currentNonce else {
                finish(.failure(NSError(domain: "AppleSignIn", code: -2,
                                        userInfo: [NSLocalizedDescriptionKey: String(localized: "Missing login nonce.")])))
                return
            }
            guard let tokenData = appleIDCredential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8) else {
                finish(.failure(NSError(domain: "AppleSignIn", code: -3,
                                        userInfo: [NSLocalizedDescriptionKey: String(localized: "Unable to fetch identity token.")])))
                return
            }

            var fullName: PersonNameComponents? = appleIDCredential.fullName
            if let fn = fullName,
               (fn.givenName ?? "").isEmpty && (fn.familyName ?? "").isEmpty {
                fullName = nil
            }

            authorizationCode = appleIDCredential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            let credential = OAuthProvider.appleCredential(withIDToken: idToken,
                                                           rawNonce: nonce,
                                                           fullName: fullName)
            finish(.success(credential))
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController,
                                             didCompleteWithError error: Error) {
        Task { @MainActor in
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<AuthCredential, Error>) {
        let cont = continuation
        continuation = nil
        currentNonce = nil
        switch result {
        case .success(let cred): cont?.resume(returning: cred)
        case .failure(let err):  cont?.resume(throwing: err)
        }
    }
}

extension AppleSignInCoordinator: ASAuthorizationControllerPresentationContextProviding {
    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let foreground = scenes.first { $0.activationState == .foregroundActive }
            // The last resort used to be a bare `ASPresentationAnchor()`: a new,
            // empty window attached to no scene. Apple's sheet then has nowhere
            // to appear, and because nothing fails either, the delegate never
            // fires and the caller waits forever. Every real window is a better
            // answer than that, so try each before settling for one.
            return foreground?.windows.first(where: \.isKeyWindow)
                ?? foreground?.windows.first
                ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
                ?? scenes.flatMap(\.windows).first
                ?? ASPresentationAnchor()
        }
    }
}
