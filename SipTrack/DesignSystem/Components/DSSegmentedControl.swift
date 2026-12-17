import SwiftUI

/// The tabs at the top of a screen that switch what is under them: "All time · Monthly ·
/// Compare". Its text stops growing at the largest standard size, like the system's own;
/// past that a long press shows the segment large.
///
/// `fitsContent` makes it as wide as its titles, for a small switch beside a section's
/// label ("Photos · Stats"); otherwise it fills the width and its segments share it.
struct DSSegmentedControl<Value: Hashable>: View {
    @Binding private var selection: Value
    private let segments: [(value: Value, title: String)]
    private let fitsContent: Bool

    init(selection: Binding<Value>, segments: [(value: Value, title: String)], fitsContent: Bool = false) {
        _selection = selection
        self.segments = segments
        self.fitsContent = fitsContent
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(segments.indices, id: \.self) { index in
                segment(segments[index].value, title: segments[index].title)
            }
        }
        .padding(DSSpacing.xxs)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        // As wide as its titles, whatever a row offers: beside a spacer it would
        // otherwise be given less and cut them.
        .fixedSize(horizontal: fitsContent, vertical: false)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ value: Value, title: String) -> some View {
        let isSelected = value == selection
        return Button {
            selection = value
        } label: {
            Text(title)
                .dsText(.footnote, weight: .semibold)
                // Only the text is held back, so the large content viewer below still
                // sees the size the person chose.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(isSelected ? DSColor.textPrimary : DSColor.textSecondary)
                .padding(.horizontal, fitsContent ? DSSpacing.s : DSSpacing.xxs)
                .frame(maxWidth: fitsContent ? nil : .infinity, minHeight: Self.segmentHeight)
                .background(isSelected ? DSColor.surfaceRaised : DSColor.surface,
                            in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
                .dsTouchTarget(height: Self.segmentHeight)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Text(title)
        }
    }

    /// The control's height less the gap round its segments.
    private static var segmentHeight: CGFloat {
        DSSize.segmentedControl - 2 * DSSpacing.xxs
    }
}
