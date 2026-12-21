import SwiftUI
import UIKit

// MARK: - Links and words

enum SettingsLinks {
    static let privacyPolicy = URL(string: "https://tracksip.online/policy")!
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let anthropicPrivacy = URL(string: "https://www.anthropic.com/legal/privacy")!
    /// Tracksip's page in iPhone Settings, the only place a refused permission comes back.
    static let iPhoneSettings = URL(string: UIApplication.openSettingsURLString)!
}

/// The words on Settings rows, kept out of the views so the tests can reach them.
enum SettingsCopy {
    /// The pill on the profile card while there is something to do in Account.
    static func headerPill(isSignedIn: Bool, hasPhone: Bool) -> String? {
        isSignedIn && !hasPhone ? "Add phone" : nil
    }

    static func aiDetail(enabled: Bool?) -> String {
        enabled == true ? "On" : "Off"
    }

    /// "62 kg": the weight the alcohol estimate uses.
    static func bodyDetail(_ profile: UserProfile) -> String {
        "\(Int(profile.weightKg)) kg"
    }

    /// "0.08%": the limit warnings use, which is the country's limit for the driver type
    /// once a country is set.
    static func limitDetail(_ profile: UserProfile) -> String {
        BACFormat.percent(profile.resolvedBACLimit, .limit)
    }

    /// Under the name on the profile card. With no name the @username is the title, so
    /// it isn't repeated here.
    static func headerSubtitle(username: String, hasName: Bool) -> String {
        hasName ? "@\(username)" : "Account"
    }

    /// "2 of 3": how many of the Lock Screen's places are taken.
    static func lockScreenDetail(chosen: Int) -> String {
        "\(min(chosen, LockScreenDrinks.limit)) of \(LockScreenDrinks.limit)"
    }
}

// MARK: - A page

/// The frame of every Settings page: its groups one under the other, on the background,
/// scrolling, with the title in the bar.
struct SettingsScrollPage<Content: View>: View {
    private let title: String
    private let largeTitle: Bool
    private let content: Content

    init(_ title: String, largeTitle: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.largeTitle = largeTitle
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(largeTitle ? .large : .inline)
    }
}

/// A group with its label above and its explanation under it, the way every page lays
/// out what it holds.
struct SettingsSection<Content: View, Footer: View>: View {
    private let title: String?
    private let content: Content
    private let footer: Footer

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                DSSectionLabel(title)
            } else {
                Spacer().frame(height: DSSpacing.m)
            }
            DSListGroup {
                content
            }
            footer
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .padding(.horizontal, DSSpacing.xxs)
                .padding(.top, DSSpacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension SettingsSection where Footer == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, footer: { EmptyView() })
    }
}

/// A group's footer: why the last change failed, in red, or else what the group is for.
struct SettingsFooterText: View {
    private let text: String?
    private let error: String?

    init(_ text: String? = nil, error: String?) {
        self.text = text
        self.error = error
    }

    var body: some View {
        if let error {
            Text(error)
                .foregroundStyle(DSColor.danger)
        } else if let text {
            Text(text)
        }
    }
}

// MARK: - Rows

/// A row that opens a page: an icon, the title, its value and a chevron.
struct SettingsLinkRow<Destination: View>: View {
    private let title: String
    private let icon: String?
    private let value: String?
    private let subtitle: String?
    private let destination: Destination

    init(_ title: String, icon: String? = nil, value: String? = nil, subtitle: String? = nil,
         @ViewBuilder destination: () -> Destination) {
        self.title = title
        self.icon = icon
        self.value = value
        self.subtitle = subtitle
        self.destination = destination()
    }

    var body: some View {
        NavigationLink {
            destination
                .endsAboveAppTabBar()
        } label: {
            SettingsRowLabel(title, icon: icon, value: value, subtitle: subtitle)
        }
        .buttonStyle(.dsListRow)
    }
}

/// What a row that opens something shows. In a `Button` or a `NavigationLink` with
/// `.buttonStyle(.dsListRow)`.
struct SettingsRowLabel: View {
    private let title: String
    private let icon: String?
    private let value: String?
    private let subtitle: String?
    private let accessory: DSListAccessory

    init(_ title: String, icon: String? = nil, value: String? = nil, subtitle: String? = nil,
         accessory: DSListAccessory = .chevron) {
        self.title = title
        self.icon = icon
        self.value = value
        self.subtitle = subtitle
        self.accessory = accessory
    }

    var body: some View {
        DSListRow(title, subtitle: subtitle.map { Text($0) }, size: subtitle == nil ? .compact : .regular,
                  subtitleLineLimit: nil, accessory: accessory, leading: {
            if let icon {
                DSIconTile(systemName: icon)
            }
        }, trailing: {
            if let value {
                DSListValue(value)
                    .lineLimit(1)
            }
        })
    }
}

/// A switch with an optional icon and a line under its title saying what it does. Saves
/// as it flips, through the binding.
struct SettingsToggleRow: View {
    private let title: String
    private let subtitle: String?
    private let icon: String?
    @Binding private var isOn: Bool

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: DSSpacing.s) {
                if let icon {
                    DSIconTile(systemName: icon)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .dsText(.body, weight: .medium)
                        .foregroundStyle(DSColor.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .dsText(.footnote)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(DSColor.success)
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .frame(minHeight: subtitle == nil ? DSSize.rowCompact : DSSize.row)
    }
}

/// A choice of a few under its title, with a line under it when the choice needs saying.
struct SettingsPickerRow<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let segments: [(value: Value, title: String)]
    private let note: String?

    init(_ title: String, selection: Binding<Value>, segments: [(value: Value, title: String)],
         note: String? = nil) {
        self.title = title
        _selection = selection
        self.segments = segments
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(title)
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            DSSegmentedControl(selection: $selection, segments: segments)
            if let note {
                Text(note)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }
}

/// A title with its number at the end, over a stepper or a slider.
struct SettingsValueLabel: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            Text(title)
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            Spacer(minLength: DSSpacing.xs)
            Text(value)
                .dsText(.body)
                .monospacedDigit()
                .foregroundStyle(DSColor.textSecondary)
        }
    }
}

/// A word in a capsule at the end of a row: what the row does ("Edit", "Allow") or what is
/// left to do ("Add phone"). Drawn, not a button: the whole row is the button.
struct SettingsPill: View {
    private let title: String
    private let kind: DSPillButtonStyle.Kind

    init(_ title: String, kind: DSPillButtonStyle.Kind = .neutral) {
        self.title = title
        self.kind = kind
    }

    var body: some View {
        Text(title)
            .dsText(.footnote, weight: .semibold)
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, DSSpacing.s)
            .frame(minHeight: DSSize.pill)
            .background(kind.background, in: Capsule())
    }
}

/// A row that opens a web page outside the app.
struct SettingsWebRow: View {
    private let title: String
    private let url: URL

    init(_ title: String, url: URL) {
        self.title = title
        self.url = url
    }

    var body: some View {
        Link(destination: url) {
            SettingsRowLabel(title, accessory: .symbol("arrow.up.right"))
        }
        .buttonStyle(.dsListRow)
    }
}

/// A row that is one action: Sign out, Remove number. Red only when it deletes.
struct SettingsActionRow: View {
    private let title: String
    private let isDestructive: Bool
    private let isBusy: Bool
    private let action: () -> Void

    init(_ title: String, isDestructive: Bool = false, isBusy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isDestructive = isDestructive
        self.isBusy = isBusy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.xs) {
                if isBusy {
                    ProgressView()
                        .tint(isDestructive ? DSColor.danger : DSColor.textSecondary)
                }
                Text(title)
                    .dsText(.body, weight: .medium)
                    .foregroundStyle(isDestructive ? DSColor.danger : DSColor.textPrimary)
                    .multilineTextAlignment(.center)
            }
            // Room above and below once the text is larger than the row.
            .padding(.vertical, DSSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: DSSize.rowCompact)
            .padding(.horizontal, DSSpacing.m)
        }
        .buttonStyle(.dsListRow)
        .disabled(isBusy)
    }
}

/// The Getting Started arrow above the row it points at. To scroll to it, give the whole
/// `SettingsSection` the `.id`: a row inside a group loses its own.
struct SettingsGuideHint: View {
    private let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Label(title, systemImage: "arrow.down")
            .dsText(.footnote, weight: .semibold)
            .foregroundStyle(DSColor.accent)
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The Getting Started outline around the row a hint points at, drawn inside the row
    /// so the group's rounded clip does not cut it.
    func settingsGuideHighlight(_ isOn: Bool) -> some View {
        overlay {
            if isOn {
                RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
                    .strokeBorder(DSColor.accent, lineWidth: DSSize.hairline * 2)
                    .padding(DSSpacing.xxs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
