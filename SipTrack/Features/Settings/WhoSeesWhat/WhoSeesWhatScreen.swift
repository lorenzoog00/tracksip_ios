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
        SettingsScrollPage("Who sees what") {
            SettingsSection("Your nights") {
                SettingsToggleRow("Incognito by default",
                                  subtitle: "New nights are hidden from friends unless you turn it off.",
                                  isOn: profileStore.binding(\.incognitoByDefault))
            }
            SettingsSection("Your photos") {
                SettingsToggleRow("Show BAC on my photos",
                                  subtitle: "Friends see your BAC on photos you post. Applies to new photos.",
                                  isOn: profileStore.binding(\.showBACOnPhotos))
            }
            SettingsSection("Your stats") {
                SettingsToggleRow("Show my stats to friends",
                                  subtitle: "Nights logged, 90-day averages and your favorite drink. Incognito nights never count.",
                                  isOn: shareStatsBinding)
            }
        }
    }
}
