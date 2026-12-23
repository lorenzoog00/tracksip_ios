import SwiftUI

// MARK: - Who sees what

/// What friends see of your nights, your photos and your stats.
struct WhoSeesWhatScreen: View {
    @Environment(ProfileStore.self) private var profileStore
    @Environment(SessionStore.self) private var session

    /// Off deletes the stats doc friends read; on publishes it. Synced with the account.
    private var shareStatsBinding: Binding<Bool> {
        Binding(get: { profileStore.userProfile.shareStatsWithFriends },
                set: { profileStore.setShareStatsWithFriends($0, signedIn: session.currentUserId != nil) })
    }

    var body: some View {
        SettingsScrollPage(String(localized: "Who sees what")) {
            SettingsSection(String(localized: "Your nights")) {
                DSToggleRow(String(localized: "Incognito by default"),
                                  subtitle: String(localized: "New nights are hidden from friends unless you turn it off."),
                                  isOn: profileStore.binding(\.incognitoByDefault))
            }
            SettingsSection(String(localized: "Your photos")) {
                DSToggleRow(String(localized: "Show BAC on my photos"),
                                  subtitle: String(localized: "Friends see your BAC on photos you post. Applies to new photos."),
                                  isOn: profileStore.binding(\.showBACOnPhotos))
            }
            SettingsSection(String(localized: "Your stats")) {
                DSToggleRow(String(localized: "Show my stats to friends"),
                                  subtitle: String(localized: "Nights logged, 90-day averages and your favorite drink. Incognito nights never count."),
                                  isOn: shareStatsBinding)
            }
        }
    }
}
