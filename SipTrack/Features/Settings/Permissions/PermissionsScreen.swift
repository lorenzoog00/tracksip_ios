import SwiftUI
import UIKit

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
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

/// The page drawn from the statuses, so a picture of it needs no phone.
struct PermissionsContent: View {
    let statuses: [DevicePermission: PermissionStatus]
    let onTap: (DevicePermission) -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        SettingsScrollPage("Permissions") {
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
    }

    private func row(_ permission: DevicePermission) -> some View {
        let status = statuses[permission]
        return Button {
            onTap(permission)
        } label: {
            DSListRow(PermissionCopy.title(permission), subtitle: Text(PermissionCopy.purpose(permission)),
                      subtitleLineLimit: nil, accessory: status == .notAsked ? .none : .chevron, leading: {
                DSIconTile(systemName: PermissionCopy.icon(permission))
            }, trailing: {
                if status == .notAsked {
                    Text("Allow")
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.onPrimary)
                        .padding(.horizontal, DSSpacing.s)
                        .frame(minHeight: DSSize.pill)
                        .background(DSColor.primaryFill, in: Capsule())
                } else {
                    DSListValue(status.map(PermissionCopy.status) ?? "…")
                }
            })
        }
        .buttonStyle(.dsListRow)
        .accessibilityHint(status == .notAsked ? "Asks for it" : "Opens iPhone Settings")
    }
}

/// The words of the Permissions page.
enum PermissionCopy {
    static func title(_ permission: DevicePermission) -> String {
        switch permission {
        case .camera: "Camera"
        case .photos: "Photos"
        case .contacts: "Contacts"
        case .notifications: "Notifications"
        case .location: "Location"
        }
    }

    static func purpose(_ permission: DevicePermission) -> String {
        switch permission {
        case .camera: "Photos of your night"
        case .photos: "Saving your photos to your library"
        case .contacts: "Finding friends who use Tracksip"
        case .notifications: "Friends, water reminders and app news"
        case .location: "Offering your country's drink-drive limit"
        }
    }

    static func icon(_ permission: DevicePermission) -> String {
        switch permission {
        case .camera: "camera.fill"
        case .photos: "photo.on.rectangle"
        case .contacts: "person.crop.circle"
        case .notifications: "bell.fill"
        case .location: "location.fill"
        }
    }

    static func status(_ status: PermissionStatus) -> String {
        switch status {
        case .notAsked: "Not asked"
        case .allowed: "Allowed"
        case .limited: "Limited"
        case .denied: "Off"
        }
    }
}
