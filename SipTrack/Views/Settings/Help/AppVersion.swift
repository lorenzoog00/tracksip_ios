import Foundation

// MARK: - Which build this is

/// The marketing version is the same across every build of a release, so on its
/// own it cannot tell a TestFlight build from the App Store one. The build
/// number is what actually identifies it, and it is the thing worth putting in
/// a bug report.
enum AppVersion {
    static var current: String {
        format(
            shortVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// The line at the foot of Settings: "Tracksip 1.0.12 (202611300618)".
    static var settingsFooter: String {
        footer(
            shortVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    /// Split from `current` so the shape is pinned by tests rather than by
    /// whatever the test bundle happens to carry in its own Info.plist.
    nonisolated static func format(shortVersion: String?, build: String?) -> String {
        "Version " + versionAndBuild(shortVersion: shortVersion, build: build)
    }

    nonisolated static func footer(shortVersion: String?, build: String?) -> String {
        "Tracksip " + versionAndBuild(shortVersion: shortVersion, build: build)
    }

    private nonisolated static func versionAndBuild(shortVersion: String?, build: String?) -> String {
        let version = shortVersion.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        guard let build, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }
}
