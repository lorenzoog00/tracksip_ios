import SwiftUI

/// A search field. It only draws the field: what the keyboard does (capitals, correction,
/// the return key) is set on it by the screen, with the usual modifiers.
struct DSSearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            Image(systemName: "magnifyingglass")
                .dsText(.body, color: DSColor.textTertiary)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(DSColor.textTertiary))
                .dsText(.body, color: DSColor.textPrimary)
                .tint(DSColor.textPrimary)
                .focused($isFocused)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .dsText(.body, color: DSColor.textTertiary)
                        .dsTouchTarget(width: DSTextStyle.body.size, height: DSTextStyle.body.size)
                }
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityLabel("Clear search")
                // Its own fade: the field may be moving with the screen, and moves as one.
                .transition(.opacity.animation(DSMotion.fade))
            }
        }
        .padding(.horizontal, DSSpacing.s)
        // Air for large text, which is taller than the field's own height.
        .padding(.vertical, DSSpacing.xs)
        .frame(minHeight: DSSize.searchField)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        .dsTouchTarget(height: DSSize.searchField)
        // A touch anywhere on the field, its edges included, starts typing.
        .onTapGesture {
            isFocused = true
        }
    }
}
