import UIKit
import AppTrackingTransparency
import OSLog

/// Apple's tracking prompt. Meta's and TikTok's SDKs read the answer (`AdAttribution`) to
/// tell which installs came from Tracksip's own ad campaigns; with a "no" they fall back
/// to SKAdNetwork. The app shows no ads itself.
///
/// The prompt waits for the tabs (`ConsentTiming`): never over the welcome, sign-up, the
/// launch logo or the update wall. RootView opens and shuts it.
@MainActor
final class TrackingPermission {
    static let shared = TrackingPermission()
    private init() {}

    private let log = Logger(subsystem: "com.siptrack.ads", category: "tracking")
    private var promptsAllowed = false
    /// The system has taken the question, so it is not put again this run.
    private var asked = false

    /// RootView, whenever the tabs come or go. Opening asks if the question is still due.
    func setPromptsAllowed(_ allowed: Bool) async {
        promptsAllowed = allowed
        guard allowed else { return }
        await askIfDue()
    }

    /// Call on every foreground: picks up a prompt that was put off because the app
    /// was not active yet, or that the system dropped.
    func refreshOnForeground() async {
        await askIfDue()
    }

    /// Whether to put the question now. Pure, so it is tested.
    nonisolated static func shouldAsk(notDetermined: Bool, appActive: Bool,
                                      promptsAllowed: Bool, alreadyAsked: Bool) -> Bool {
        notDetermined && appActive && promptsAllowed && !alreadyAsked
    }

    private func askIfDue() async {
        guard Self.shouldAsk(
            notDetermined: ATTrackingManager.trackingAuthorizationStatus == .notDetermined,
            appActive: UIApplication.shared.applicationState == .active,
            promptsAllowed: promptsAllowed,
            alreadyAsked: asked
        ) else { return }
        asked = true
        let status = await ATTrackingManager.requestTrackingAuthorization()
        // The system drops the prompt silently when it comes too early. Still undecided
        // means it never showed: the next foreground asks again. Read from the system,
        // not from the answer above, which is not to be trusted for a dropped prompt.
        asked = ATTrackingManager.trackingAuthorizationStatus != .notDetermined
        log.info("ATT status=\(status.rawValue, privacy: .public)")
    }
}
