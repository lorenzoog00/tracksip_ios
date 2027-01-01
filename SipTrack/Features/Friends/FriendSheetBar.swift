import SwiftUI

/// The bar of a friend's sheet: the X, the title in the middle and, at the end, `trailing`: a
/// button, or `IconButtonSpace` for none.
struct FriendSheetBar<Trailing: View>: View {
    let title: LocalizedStringKey
    let onClose: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            DSIconButton(systemName: "xmark", label: String(localized: "Close"), action: onClose)
            Text(title)
                .dsText(.headline, color: DSColor.textPrimary)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            trailing
        }
    }
}

/// The room of an icon button that isn't there, so a bar's title stays centred.
struct IconButtonSpace: View {
    var body: some View {
        Color.clear
            .frame(width: DSSize.iconButton, height: DSSize.iconButton)
    }
}
