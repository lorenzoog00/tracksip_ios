import SwiftUI

// MARK: - Shared pieces

enum SettingsStyle {
    static let rowHeight: CGFloat = 52
    static let separator = Color(hex: "#22222E")
    static let tile = Color(hex: "#22222E")
    static let goldTile = Color(hex: "#2A2312")
    static let chevron = Color(hex: "#5C5C68")
    /// Switches are the system green; gold is kept for AI.
    static let switchTint = Color.green
}

enum SettingsLinks {
    static let privacyPolicy = URL(string: "https://tracksip.online/policy")!
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let anthropicPrivacy = URL(string: "https://www.anthropic.com/legal/privacy")!
}

/// The words on Settings rows, kept out of the views so the tests can reach them.
enum SettingsCopy {
    static func accountDetail(isSignedIn: Bool, hasPhone: Bool) -> String {
        guard isSignedIn else { return "Sign in" }
        return hasPhone ? "Phone added" : "Add phone"
    }

    /// "62 kg · 0.08%": the weight and the limit warnings use, which is the country's
    /// limit for the driver type once a country is set.
    static func bodyDetail(_ profile: UserProfile) -> String {
        "\(Int(profile.weightKg)) kg · " + String(format: "%.2f%%", profile.resolvedBACLimit)
    }

    static func aiDetail(enabled: Bool?) -> String {
        enabled == true ? "On" : "Off"
    }

    /// Under the name on the profile card. With no name the @username is the title, so
    /// it isn't repeated here.
    static func headerSubtitle(username: String, hasName: Bool) -> String {
        hasName ? "@\(username) · Edit profile" : "Edit profile"
    }
}

extension View {
    /// The look every Settings page shares: inset groups on the app background.
    func settingsList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppColors.background)
            .environment(\.defaultMinListRowHeight, SettingsStyle.rowHeight)
    }

    /// Rows on the surface colour with the darker separators.
    func settingsRows() -> some View {
        listRowBackground(AppColors.surface)
            .listRowSeparatorTint(SettingsStyle.separator)
    }
}

/// A row's icon: a white glyph on a dark tile, or gold on gold for AI.
struct SettingsIcon: View {
    let systemName: String
    var gold = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(gold ? AppColors.accent : AppColors.text)
            .frame(width: 30, height: 30)
            .background(gold ? SettingsStyle.goldTile : SettingsStyle.tile,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icon, title and a grey detail on the right. The chevron comes from the link.
struct SettingsRowLabel: View {
    var icon: String? = nil
    var goldIcon = false
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                SettingsIcon(systemName: icon, gold: goldIcon)
            }
            Text(title)
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A row that opens a web page.
struct SettingsExternalRow: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(AppColors.text)
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SettingsStyle.chevron)
                .accessibilityHidden(true)
        }
    }
}

/// The chevron for a button row that doesn't push (a sheet, another tab).
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(SettingsStyle.chevron)
            .accessibilityHidden(true)
    }
}

/// A switch with an optional icon, and an optional line under its title.
struct SettingsSwitch: View {
    var icon: String? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var emphasized = false

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let icon {
                    SettingsIcon(systemName: icon)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fontWeight(emphasized ? .semibold : .regular)
                        .foregroundStyle(AppColors.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(AppColors.textSecondary)
                    }
                }
            }
        }
        .tint(SettingsStyle.switchTint)
    }
}

/// The Getting Started arrow above the row it points at. Give it `.id(target)` so
/// the page can scroll to it.
struct SettingsGuideHint: View {
    let title: LocalizedStringKey

    var body: some View {
        Label(title, systemImage: "arrow.down")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.accentWarm)
    }
}
