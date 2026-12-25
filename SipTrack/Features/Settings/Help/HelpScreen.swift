import SwiftUI

// MARK: - Help

/// Getting started, the guide, the photos kept on this phone, the legal pages and which
/// build this is. The admin's photo review sits here too, for the accounts in `AdminAccess`.
struct HelpScreen: View {
    @Environment(NightStore.self) private var nights
    @Environment(SessionStore.self) private var session
    @Environment(SettingsEnvironment.self) private var settings
    /// What the night photos folder holds, read each time the page opens.
    @State private var photoSurvey: NightPhotoSurvey.Result?

    var body: some View {
        SettingsScrollPage(String(localized: "Help")) {
            SettingsSection(String(localized: "Learn")) {
                if session.currentUserId != nil {
                    // A Route, so its own "Show me" links stay on the same stack.
                    NavigationLink(value: Route.gettingStarted) {
                        SettingsRowLabel(String(localized: "Getting started"), icon: "flag.fill")
                    }
                    .buttonStyle(.dsListRow)
                }
                SettingsLinkRow(String(localized: "Alcohol & BAC guide"), icon: "book.fill") {
                    LearnView()
                }
            }
            SettingsSection(String(localized: "This phone")) {
                SettingsLinkRow(String(localized: "Photos on this phone"), icon: "photo.on.rectangle",
                                subtitle: PhotoStorageCopy.rowSubtitle(photoSurvey)) {
                    PhotoStorageScreen(survey: photoSurvey ?? NightPhotoSurvey.Result(),
                                       search: NightPhotoRecovery.lastSearch())
                }
                .contentTransition(.opacity)
            }
            SettingsSection(String(localized: "Legal")) {
                SettingsWebRow(title: String(localized: "Privacy Policy"), url: SettingsLinks.privacyPolicy)
                SettingsWebRow(title: String(localized: "Terms of Use"), url: SettingsLinks.termsOfUse)
            }
            // Hidden admin tools, shown only to `AdminAccess.uids`. The server checks its own
            // admin list on every call, so this only hides the row.
            if AdminAccess.canReviewPhotos(uid: session.currentUserId) {
                SettingsSection(String(localized: "Admin")) {
                    SettingsLinkRow(String(localized: "Review photos"), icon: "photo.badge.checkmark") {
                        PhotoReviewScreen(service: FirebasePhotoReviewService())
                    }
                }
            }
            versionRow
        }
        .animation(DSMotion.fade, value: photoSurvey == nil)
        .task(id: nights.photoRevision) {
            let known = nights.events.map {
                NightPhotoRecovery.Night(id: $0.id, start: $0.startTime, end: $0.endTime)
            }
            let root = NightPhotoStore.rootFolder
            photoSurvey = await Task.detached(priority: .utility) {
                NightPhotoSurvey.survey(root: root, nights: known)
            }.value
        }
    }

    /// Which build this actually is. Without it there is no way to tell a TestFlight build
    /// from the App Store one from inside the app, and a fix sitting in TestFlight looks
    /// exactly like a fix that does not work. Tap to copy, so a bug report can say which
    /// build it came from.
    private var versionRow: some View {
        Button {
            settings.copy(AppVersion.current)
        } label: {
            Text(AppVersion.settingsFooter)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
                .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
        }
        .buttonStyle(DSPlainButtonStyle())
        .padding(.top, DSSpacing.m)
        .accessibilityLabel("App version \(AppVersion.current). Double tap to copy.")
    }
}
