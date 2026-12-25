import SwiftUI

/// One toast: a pill just as wide as what it says, centred, with no backdrop, so the screen
/// around it keeps working. `run` is its button (a tap, or a magic tap anywhere on it with
/// VoiceOver); `focusChanged` says whether VoiceOver is on it, which holds it up;
/// `moved` gives its frame on screen, the only place its window takes touches.
struct ToastCard: View {
    let toast: Toast
    let run: (ToastAction) -> Void
    let focusChanged: (Bool) -> Void
    let moved: (CGRect) -> Void

    /// Which part of which toast VoiceOver is on: the next toast's message is a new place.
    nonisolated private enum Focus: Hashable {
        case message(UUID)
        case action(UUID)
    }

    @AccessibilityFocusState private var focus: Focus?
    @State private var cardFrame: CGRect = .zero
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the button goes under the message: side by side, a whole
    /// "Undo" left the message too little room, and "Posted" broke as "Post-ed".
    private var stacksAction: Bool { toast.action != nil && dynamicTypeSize.isAccessibilitySize }

    /// As tall as its button; a message that wraps keeps its round ends.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DSSize.touchTarget / 2, style: .continuous)
    }

    var body: some View {
        // One pill for as long as toasts follow each other: what it says fades over to the
        // next, and the pill eases to its width.
        ZStack { row.id(toast.id).transition(.opacity) }
            .padding(.leading, DSSpacing.m)
            .padding(.trailing, toast.action != nil && !stacksAction ? DSSpacing.xxs : DSSpacing.m)
            .frame(minHeight: DSSize.touchTarget)
            .background { shape.fill(DSColor.surface) }
            .overlay { shape.strokeBorder(DSColor.separator, lineWidth: DSSize.hairline).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.4), radius: DSSpacing.s, y: DSSpacing.xs)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { cardFrame = $0 }
            .onChange(of: cardFrame, initial: true) { _, frame in moved(frame) }
            .onChange(of: toast.id) { moved(cardFrame) }
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.xs)
            // Up for as long as VoiceOver is on it.
            .onChange(of: focus) { _, now in focusChanged(now != nil) }
    }

    @ViewBuilder
    private var row: some View {
        if stacksAction {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DSSpacing.s) {
                    icon
                    messageText
                }
                actionButton
                    // Its word lines up with the icon on the left edge, its 44 pt target intact.
                    .padding(.leading, -DSSpacing.s)
            }
        } else {
            HStack(spacing: DSSpacing.s) {
                icon
                messageText
                actionButton
            }
        }
    }

    private var icon: some View {
        Image(systemName: toast.icon)
            .dsText(.headline, weight: .bold, color: toast.tone.color)
            .accessibilityHidden(true)
    }

    private var messageText: some View {
        Text(toast.message)
            .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            // Room above and below a message that wraps; one line sits in the pill.
            .padding(.vertical, DSSpacing.s)
            .accessibilityFocused($focus, equals: Focus.message(toast.id))
            .modifier(ToastMagicTap(perform: magicTap))
    }

    @ViewBuilder
    private var actionButton: some View {
        if let action = toast.action {
            Button { run(action) } label: {
                // Never cut short ("U…"): the button keeps its whole width, and the message
                // wraps beside it instead.
                Text(action.title)
                    .dsText(.body, weight: .semibold, color: DSColor.accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, DSSpacing.s)
                    .frame(minWidth: DSSize.touchTarget, minHeight: DSSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPlainButtonStyle())
            // First to get its room in the row; the message takes what is left.
            .layoutPriority(1)
            .accessibilityFocused($focus, equals: Focus.action(toast.id))
            .modifier(ToastMagicTap(perform: magicTap))
        }
    }

    /// The magic tap for both parts: the button's handler, or nothing when there is none.
    private var magicTap: (() -> Void)? {
        guard let action = toast.action else { return nil }
        return { run(action) }
    }
}

/// Magic tap runs `perform` on this element; without one, nothing is added, so a magic
/// tap there keeps its system meaning (play or pause audio). A toast's button never
/// changes, so the branch is fixed for the life of the view.
private struct ToastMagicTap: ViewModifier {
    let perform: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let perform {
            content.accessibilityAction(.magicTap) { perform() }
        } else {
            content
        }
    }
}
