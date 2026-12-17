import SwiftUI
import UIKit

struct SettingsHelpSection: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        Section {
            if appState.currentUserId != nil {
                // A Route, so its own "Show me" links stay on the same stack.
                NavigationLink(value: Route.gettingStarted) {
                    SettingsRowLabel(title: "Getting started")
                }
            }
            NavigationLink {
                LearnView()
                    .endsAboveAppTabBar()
            } label: {
                SettingsRowLabel(title: "Alcohol & BAC guide")
            }
            Link(destination: SettingsLinks.privacyPolicy) {
                SettingsExternalRow(title: "Privacy Policy")
            }
            Link(destination: SettingsLinks.termsOfUse) {
                SettingsExternalRow(title: "Terms of Use")
            }
        } header: {
            Text("Help")
        }
        .settingsRows()

        // Hidden admin tools, shown only to `AdminAccess.uids`. The server checks its
        // own admin list on every call, so this only hides the row.
        if AdminAccess.canReviewPhotos(uid: appState.currentUserId) {
            Section {
                NavigationLink {
                    PhotoReviewView()
                        .endsAboveAppTabBar()
                } label: {
                    SettingsRowLabel(title: "Review photos")
                }
            } header: {
                Text("Admin")
            }
            .settingsRows()
        }
    }
}

/// Which build this actually is.
///
/// Without it there is no way to tell a TestFlight build from the App Store one from
/// inside the app, and a fix that is sitting in TestFlight looks exactly like a fix
/// that does not work. Tap to copy, so a bug report can say which build it came from.
struct SettingsVersionFooter: View {
    @State private var versionCopied = false

    var body: some View {
        Section {
            Button {
                copyVersion()
            } label: {
                Text(versionCopied ? "Copied" : AppVersion.settingsFooter)
                    .font(.footnote)
                    .foregroundStyle(versionCopied ? AppColors.accent : SettingsStyle.chevron)
                    .frame(maxWidth: .infinity)
            }
            .accessibilityLabel("App version \(AppVersion.current). Double tap to copy.")
            .listRowBackground(Color.clear)
        }
    }

    private func copyVersion() {
        UIPasteboard.general.string = AppVersion.current
        withAnimation(.easeOut(duration: 0.15)) { versionCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.2)) { versionCopied = false }
        }
    }
}
