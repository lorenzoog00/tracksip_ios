import SwiftUI

/// The app's full-width button: `.buttonStyle(.dsPrimary)`, `.dsSecondary` or
/// `.dsDestructive`. A screen has one primary button at most, and it is white.
struct DSButtonStyle: ButtonStyle {
    nonisolated enum Kind {
        case primary
        case secondary
        case destructive

        var foreground: Color {
            switch self {
            case .primary: DSColor.onPrimary
            case .secondary: DSColor.textPrimary
            case .destructive: DSColor.danger
            }
        }

        var background: Color {
            switch self {
            case .primary: DSColor.primaryFill
            case .secondary, .destructive: DSColor.surface
            }
        }
    }

    private let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: Kind) {
        self.kind = kind
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .dsText(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(maxWidth: .infinity, minHeight: DSSize.button)
            .background(kind.background, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .opacity(DSOpacity.control(isPressed: configuration.isPressed, isEnabled: isEnabled))
    }
}

/// The small button that sits in a row or beside a title: `.buttonStyle(.dsPill)` for the
/// neutral one, `.dsPill(.primary)` for the row's main action, `.dsPill(.destructive)` to
/// end or remove something.
struct DSPillButtonStyle: ButtonStyle {
    nonisolated enum Kind {
        case neutral
        case primary
        case destructive

        var foreground: Color {
            switch self {
            case .neutral: DSColor.textPrimary
            case .primary: DSColor.onPrimary
            case .destructive: DSColor.danger
            }
        }

        var background: Color {
            switch self {
            case .neutral: DSColor.surfaceRaised
            case .primary: DSColor.primaryFill
            case .destructive: DSColor.surface
            }
        }
    }

    private let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: Kind) {
        self.kind = kind
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .dsText(.footnote, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, DSSpacing.s)
            // Air for large text, which is taller than the pill's own height.
            .padding(.vertical, DSSpacing.xxs)
            .frame(minWidth: DSSize.touchTarget, minHeight: DSSize.pill)
            .background(kind.background, in: Capsule())
            .dsTouchTarget(height: DSSize.pill)
            .opacity(DSOpacity.control(isPressed: configuration.isPressed, isEnabled: isEnabled))
    }
}

/// No shape of its own: only how a control looks held down or disabled. For the design
/// system's own controls that draw themselves.
struct DSPlainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    init() {}

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(DSOpacity.control(isPressed: configuration.isPressed, isEnabled: isEnabled))
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var dsPrimary: DSButtonStyle { DSButtonStyle(.primary) }
    static var dsSecondary: DSButtonStyle { DSButtonStyle(.secondary) }
    static var dsDestructive: DSButtonStyle { DSButtonStyle(.destructive) }
}

extension ButtonStyle where Self == DSPillButtonStyle {
    static var dsPill: DSPillButtonStyle { DSPillButtonStyle(.neutral) }

    static func dsPill(_ kind: DSPillButtonStyle.Kind) -> DSPillButtonStyle {
        DSPillButtonStyle(kind)
    }
}
