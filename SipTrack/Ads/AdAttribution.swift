import UIKit
import OSLog
import FacebookCore
import TikTokBusinessSDK

/// Install attribution for Meta and TikTok ads: tells each network that an
/// install or open came from one of its ads, so campaigns can be
/// measured and optimized.
///
/// Both SDKs log installs, launches and App Store purchases on their own, so
/// nothing is logged by hand here (that would double count). Both read the ATT
/// answer TrackingPermission collects; with ATT denied they fall back to
/// SKAdNetwork, whose IDs are already in Info.plist.
enum AdAttribution {
    private static let log = Logger(subsystem: "com.siptrack.ads", category: "attribution")

    /// Call from `application(_:didFinishLaunchingWithOptions:)`.
    static func start(_ application: UIApplication, launchOptions: [UIApplication.LaunchOptionsKey: Any]?) {
        // Reads FacebookAppID / FacebookClientToken from Info.plist.
        ApplicationDelegate.shared.application(application, didFinishLaunchingWithOptions: launchOptions)
        startTikTok()
    }

    /// TikTok needs its App Secret, which is not in the build (see `TikTokSecret`).
    /// A launch that has it saved starts the SDK at once and refreshes the copy
    /// for next time. The first launch asks the backend and starts the SDK when
    /// the answer comes; with no answer TikTok stays off until the next launch.
    private static func startTikTok() {
        guard let tiktokAppId = Bundle.main.infoDictionary?["TikTokAppID"] as? String, !tiktokAppId.isEmpty else {
            log.info("TikTok SDK not configured; skipping")
            return
        }
        if let saved = TikTokSecret.cached() {
            startTikTok(appId: tiktokAppId, secret: saved)
            Task {
                if let fresh = await TikTokSecret.fetchOnce(), fresh != saved { TikTokSecret.save(fresh) }
            }
        } else {
            Task {
                guard let secret = await TikTokSecret.fetch() else {
                    log.info("TikTok App Secret unavailable; SDK stays off this launch")
                    return
                }
                TikTokSecret.save(secret)
                startTikTok(appId: tiktokAppId, secret: secret)
            }
        }
    }

    private static func startTikTok(appId tiktokAppId: String, secret: String) {
        guard let config = TikTokConfig(accessToken: secret, appId: appStoreId, tiktokAppId: tiktokAppId) else {
            log.info("TikTok SDK not configured; skipping")
            return
        }
        config.enablePaymentTracking()
        #if DEBUG
        config.enableDebugMode()
        #endif
        TikTokBusiness.initializeSdk(config) { success, error in
            if success {
                log.info("TikTok SDK started")
            } else {
                log.error("TikTok SDK failed: \(error?.localizedDescription ?? "unknown", privacy: .public)")
            }
        }
    }

    /// Tracksip's App Store ID, which TikTok calls the app ID.
    private static let appStoreId = "6762666633"
}
