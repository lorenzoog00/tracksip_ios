import SwiftUI

/// The app's full-width button: `.buttonStyle(.dsPrimary)`, `.dsSecondary` or
/// `.dsDestructive`. A screen has one primary button at most, and it is the brand's amber.
struct DSButtonStyle: ButtonStyle {
    nonisolated enum Kind {
        case primary
        case secondary
        case destructive

        var foreground: Color {
            switch self {
            case .primary: DSColor.onBrand
            case .secondary: DSColor.textPrimary
            case .destructive: DSColor.danger
            }
        }

        var background: Color {
            switch self {
            case .primary: DSColor.brand
            case .secondary, .destructive: DSColor.surface
            }
        }
    }

    let kind: Kind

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
            .modifier(DSControlPress(isPressed: configuration.isPressed))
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
            case .primary: DSColor.onBrand
            case .destructive: DSColor.danger
            }
        }

        var background: Color {
            switch self {
            case .neutral: DSColor.surfaceRaised
            case .primary: DSColor.brand
            case .destructive: DSColor.surface
            }
        }
    }

    let kind: Kind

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
            .modifier(DSControlPress(isPressed: configuration.isPressed))
    }
}

/// No shape of its own: only how a control looks held down or disabled. For the design
/// system's own controls that draw themselves.
struct DSPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(DSControlPress(isPressed: configuration.isPressed))
    }
}

/// A control under a finger: dimmed in its first frame, easing back when let go, and fading
/// as it is enabled or disabled. Only the opacity: a label that changes on the same tap does
/// not ride along.
private struct DSControlPress: ViewModifier {
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.animation(DSMotion.press(isPressed)) {
            $0.opacity(DSOpacity.control(isPressed: isPressed, isEnabled: isEnabled))
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var dsPrimary: DSButtonStyle { DSButtonStyle(kind: .primary) }
    static var dsSecondary: DSButtonStyle { DSButtonStyle(kind: .secondary) }
    static var dsDestructive: DSButtonStyle { DSButtonStyle(kind: .destructive) }
}

extension ButtonStyle where Self == DSPillButtonStyle {
    static var dsPill: DSPillButtonStyle { DSPillButtonStyle(kind: .neutral) }

    static func dsPill(_ kind: DSPillButtonStyle.Kind) -> DSPillButtonStyle {
        DSPillButtonStyle(kind: kind)
    }
}
