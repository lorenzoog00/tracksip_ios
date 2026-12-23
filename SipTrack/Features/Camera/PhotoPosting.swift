import Foundation

/// Whether a night's photos post, and what the camera says when they don't. Nothing posts
/// from an incognito night, and nothing posts without a username: the server has no shared
/// night to post to, so a shot then is kept on the phone exactly like an incognito one.
/// `hasUsername` is false only when my profile is known to have none
/// (`PostingIdentity.mayPost`): before it has loaded, photos post and the camera reads as
/// usual.
nonisolated enum PhotoPosting {
    static let incognitoLine = String(localized: "Incognito · photos stay on your phone")
    static let noUsernameLine = String(localized: "Pick a username to post · photos stay on your phone")

    static func posts(isIncognito: Bool, hasUsername: Bool) -> Bool {
        !isIncognito && hasUsername
    }

    /// The line under the camera's stamp (and on the hub's camera) when a shot stays on the
    /// phone; nil when it posts.
    static func privateLine(isIncognito: Bool, hasUsername: Bool) -> String? {
        if isIncognito { return incognitoLine }
        if !hasUsername { return noUsernameLine }
        return nil
    }
}

/// The one-time "Your night photos now post to your friends" notice stands between the
/// first posting shot and the shutter: no photo can post before it is answered.
nonisolated enum PhotoNoticeGate {
    /// Owed on a night that posts (not incognito, and with a username) until "Got it".
    static func mustShow(isIncognito: Bool, hasUsername: Bool, seen: Bool) -> Bool {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) && !seen
    }

    /// The shutter works once the camera is ready and no notice is owed.
    static func shutterEnabled(cameraReady: Bool, isIncognito: Bool, hasUsername: Bool, seen: Bool) -> Bool {
        cameraReady && !mustShow(isIncognito: isIncognito, hasUsername: hasUsername, seen: seen)
    }
}
