import SwiftUI

// MARK: - Permissions

/// What iOS lets Tracksip use, each with what it is for and where it stands now. A row
/// never asked shows iOS's question; any other opens Tracksip in iPhone Settings, the only
/// place a refusal can be undone. Read again whenever the app comes back to the front.
struct PermissionsScreen: View {
    @EnvironmentObject private var countryDetector: LocationCountryDetector
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var permissions = DevicePermissions()

    var body: some View {
        PermissionsContent(statuses: permissions.statuses, onTap: tap, onOpenSettings: openSettings)
            .task { await refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await refresh() } }
            }
            .onChange(of: countryDetector.status) { _, _ in
                Task { await refresh() }
            }
    }

    private func refresh() async {
        await permissions.refresh(location: countryDetector.status)
    }

    private func tap(_ permission: DevicePermission) {
        guard permissions.statuses[permission] == .notAsked else {
            openSettings()
            return
        }
        Task {
            await permissions.ask(permission, notifications: settings.requestNotifications,
                                  location: { countryDetector.requestOnce() })
            await refresh()
        }
    }

    private func openSettings() {
        openURL(SettingsLinks.iPhoneSettings)
    }
}

/// The page drawn from the statuses, so a picture of it needs no phone.
struct PermissionsContent: View {
    let statuses: [DevicePermission: PermissionStatus]
    let onTap: (DevicePermission) -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        SettingsScrollPage(String(localized: "Permissions")) {
            SettingsSection {
                ForEach(DevicePermission.allCases, id: \.self) { permission in
                    row(permission)
                }
            } footer: {
                Text("Tracksip asks for each one the first time it needs it. A permission you turned off can only be turned on again in iPhone Settings.")
            }
            Button("Open iPhone Settings", action: onOpenSettings)
                .buttonStyle(.dsSecondary)
                .padding(.top, DSSpacing.l)
        }
        .animation(DSMotion.fade, value: statuses)
    }

    private func row(_ permission: DevicePermission) -> some View {
        let status = statuses[permission]
        let copy = PermissionCopy.row(permission)
        return Button {
            onTap(permission)
        } label: {
            DSListRow(copy.title, subtitle: Text(copy.purpose),
                      subtitleLineLimit: nil, accessory: status == .notAsked ? .none : .chevron, leading: {
                DSIconTile(systemName: copy.icon)
            }, trailing: {
                if status == .notAsked {
                    SettingsPill(title: String(localized: "Allow"), kind: .primary)
                } else {
                    DSListValue(status.map(PermissionCopy.status) ?? "…")
                }
            })
        }
        .buttonStyle(.dsListRow)
        .accessibilityHint(status == .notAsked ? String(localized: "Asks for it") : String(localized: "Opens iPhone Settings"))
    }
}

/// The words of the Permissions page.
enum PermissionCopy {
    /// Each permission's name, what Tracksip uses it for, and its icon.
    static func row(_ permission: DevicePermission) -> (title: String, purpose: String, icon: String) {
        switch permission {
        case .camera: (String(localized: "Camera"), String(localized: "Photos of your night"), "camera.fill")
        case .photos: (String(localized: "Photos"), String(localized: "Saving your photos to your library"), "photo.on.rectangle")
        case .contacts: (String(localized: "Contacts"), String(localized: "Finding friends who use Tracksip"), "person.crop.circle")
        case .notifications: (String(localized: "Notifications"), String(localized: "Friends, water reminders and app news"), "bell.fill")
        case .location: (String(localized: "Location"), String(localized: "Offering your country's drink-drive limit"), "location.fill")
        }
    }

    static func status(_ status: PermissionStatus) -> String {
        switch status {
        case .notAsked: String(localized: "Not asked")
        case .allowed: String(localized: "Allowed")
        case .limited: String(localized: "Limited")
        case .denied: String(localized: "Off")
        }
    }
}
