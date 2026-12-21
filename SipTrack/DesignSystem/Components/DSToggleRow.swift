import SwiftUI

/// A switch with an optional icon and a line under its title saying what it does. Saves
/// as it flips, through the binding.
struct DSToggleRow: View {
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
