import SwiftUI

// MARK: - Privacy

/// What friends see.
struct PrivacySettingsView: View {
    @EnvironmentObject var appState: AppState

    /// Off deletes the stats doc friends read; on publishes it. Synced with the account.
    private var shareStatsBinding: Binding<Bool> {
        Binding(
            get: { appState.shareStatsWithFriends },
            set: { appState.setShareStatsWithFriends($0) }
        )
    }

    var body: some View {
        List {
            Section {
                SettingsSwitch(
                    title: "Incognito by default",
                    subtitle: "New nights are hidden from friends unless you turn it off.",
                    isOn: appState.settingBinding(\.incognitoByDefault)
                )
                SettingsSwitch(
                    title: "Show BAC on my photos",
                    subtitle: "Friends see your BAC on photos you post. Applies to new photos.",
                    isOn: appState.settingBinding(\.showBACOnPhotos)
                )
                SettingsSwitch(
                    title: "Show my stats to friends",
                    subtitle: "Nights logged, 90-day averages and your favorite drink. Incognito nights never count.",
                    isOn: shareStatsBinding
                )
            } header: {
                Text("Friends")
            }
            .settingsRows()
        }
        .settingsList()
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
