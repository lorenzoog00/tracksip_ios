import SwiftUI

/// A checklist row: a round tick, a title that wraps and is struck through once ticked, a
/// line on why under it, and an optional picture at its end. The whole row toggles. Put it
/// in a `DSListGroup`.
///
/// At the accessibility text sizes the picture moves under the text, so the text keeps the
/// width.
struct DSCheckRow<Trailing: View>: View {
    private let title: String
    private let detail: String?
    private let isOn: Bool
    private let action: () -> Void
    private let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, detail: String? = nil, isOn: Bool, action: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.isOn = isOn
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DSSpacing.s) {
                tick
                arrangement {
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(title)
                            .dsText(.body, weight: .medium)
                            .foregroundStyle(isOn ? DSColor.textSecondary : DSColor.textPrimary)
                            .strikethrough(isOn, color: DSColor.textSecondary)
                            .animation(DSMotion.fade, value: isOn)
                        if let detail {
                            Text(detail)
                                .dsText(.footnote)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                }
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(minHeight: DSSize.row)
        }
        .buttonStyle(.dsListRow)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint("Tick it off")
    }

    private var tick: some View {
        Image(systemName: "checkmark")
            .dsText(.footnote, weight: .bold)
            .dynamicTypeSize(.large)
            .foregroundStyle(isOn ? DSColor.onPrimary : Color.clear)
            .frame(width: DSSize.tick, height: DSSize.tick)
            .background(isOn ? DSColor.primaryFill : Color.clear, in: Circle())
            .overlay(Circle().strokeBorder(isOn ? Color.clear : DSColor.textTertiary, lineWidth: DSSize.progressLine))
            .animation(DSMotion.fade, value: isOn)
            .accessibilityHidden(true)
    }

    private var arrangement: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DSSpacing.s))
    }
}

