import SwiftUI

/// A round button that shows only an icon: close, back, share, decline. `label` is what
/// VoiceOver reads, and what a long press shows large to someone using big text, since the
/// icon itself stays one size like a navigation bar's.
struct DSIconButton: View {
    nonisolated enum Size {
        /// In a navigation bar or over a sheet.
        case regular
        /// Inside a row, beside a pill.
        case small

        var side: CGFloat {
            switch self {
            case .regular: DSSize.iconButton
            case .small: DSSize.iconButtonSmall
            }
        }
    }

    nonisolated enum Fill {
        /// On the background.
        case surface
        /// On a surface, such as inside a list group.
        case raised

        var color: Color {
            switch self {
            case .surface: DSColor.surface
            case .raised: DSColor.surfaceRaised
            }
        }
    }

    private let systemName: String
    private let label: String
    private let size: Size
    private let fill: Fill
    private let action: () -> Void

    init(systemName: String, label: String, size: Size = .regular, fill: Fill = .surface,
         action: @escaping () -> Void) {
        self.systemName = systemName
        self.label = label
        self.size = size
        self.fill = fill
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .dsText(.body, weight: .semibold)
                .dynamicTypeSize(.large)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: size.side, height: size.side)
                .background(fill.color, in: Circle())
                .dsTouchTarget(width: size.side, height: size.side)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: systemName)
        }
    }
}
