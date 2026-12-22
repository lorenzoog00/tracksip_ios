import FirebaseAppCheck
import FirebaseCore
import Foundation

private final class ProductionAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        AppAttestProvider(app: app)
    }
}

/// Configures Firebase once, from whichever comes first: SwiftUI building the
/// app's state objects (which, on iOS 26, happens before `didFinishLaunching`)
/// or the app delegate. That is too early for Firebase Auth's phone-auth
/// managers, so phone verification runs on a second Firebase app configured
/// later (see `FirebaseManager.preparePhoneAuth`); everything else is fine.
enum FirebaseSetup {
    /// A flag, not `FirebaseApp.app() == nil`: asking Firebase before it is
    /// configured logs an error on every cold launch.
    private static var configured = false

    static func configureIfNeeded() {
        guard !configured else { return }
        configured = true
        #if DEBUG
        // The demo (`Demo/`) never reaches the project: unconfigured, a stray call to
        // Firebase stops the app instead of reading or writing real accounts.
        if DemoWorld.isOn { return }
        #if targetEnvironment(simulator)
        // The debug token registered in the Firebase console, kept on the Mac outside the
        // repository (docs/WORKFLOW.md), so every simulator and every ⌘R passes App Check.
        if let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"],
           let token = try? String(contentsOfFile: home + "/.tracksip/appcheck-debug-token", encoding: .utf8) {
            UserDefaults.standard.set(token.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "GACAppCheckDebugToken")
        }
        #endif
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(ProductionAppCheckProviderFactory())
        #endif
        FirebaseApp.configure()
    }
}
