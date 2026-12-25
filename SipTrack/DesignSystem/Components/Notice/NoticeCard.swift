import SwiftUI

/// A notice's card, with its icon, title, message, field and buttons, and the tap on the scrim
/// around it, which `NoticeHost` draws. `dismiss` takes it off screen; a button dismisses
/// first, then runs its handler, so the notice is gone before the handler opens anything of
/// its own.
struct NoticeCard: View {
    let notice: Notice
    let dismiss: () -> Void

    @State private var fieldText = ""
    @State private var shown = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSubmit: Bool { notice.field?.isValid(fieldText) ?? true }

    /// The way out, if the notice offers one. A backdrop tap uses it, so a notice with no
    /// quiet action cannot be dismissed by accident.
    private var escape: NoticeAction? {
        notice.actions.last { $0.kind == .quiet }
    }

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { if let escape { run(escape) } }

            card
                .scaleEffect(shown || reduceMotion ? 1 : 0.94)
                .padding(.horizontal, DSSpacing.xl)
        }
        .accessibilityAddTraits(.isModal)
        .onAppear {
            // It grows into place as the host fades it in.
            withAnimation(DSMotion.settle) { shown = true }
            if notice.field != nil { fieldFocused = true }
        }
    }

    private var card: some View {
        VStack(spacing: DSSpacing.s) {
            Image(systemName: notice.icon)
                .dsPictureFont(size: DSSize.noticeIcon / 2, weight: .semibold)
                .foregroundStyle(notice.tone.color)
                .frame(width: DSSize.noticeIcon, height: DSSize.noticeIcon)
                .background(notice.tone.color.opacity(0.12), in: Circle())

            Text(notice.title)
                .dsText(.title, color: DSColor.textPrimary)
            if let message = notice.message {
                Text(message)
                    .dsText(.body, color: DSColor.textSecondary)
            }
            if let field = notice.field {
                fieldView(field)
            }

            VStack(spacing: DSSpacing.xs) {
                ForEach(notice.actions) { action in
                    button(for: action)
                }
            }
            .padding(.top, DSSpacing.xs)
        }
        .multilineTextAlignment(.center)
        .padding(DSSpacing.l)
        .frame(maxWidth: DSSize.notice)
        .background(DSColor.surfaceRaised, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private func fieldView(_ field: NoticeField) -> some View {
        Group {
            if field.isSecure {
                SecureField(field.placeholder, text: $fieldText)
            } else {
                TextField(field.placeholder, text: $fieldText)
            }
        }
        .textContentType(field.isSecure ? .password : .none)
        .keyboardType(field.keyboardType)
        .focused($fieldFocused)
        .submitLabel(.go)
        .onSubmit { if let first = notice.actions.first(where: { $0.kind != .quiet }) { run(first) } }
        .dsText(.body, color: DSColor.textPrimary)
        .multilineTextAlignment(.leading)
        .padding(DSSpacing.s)
        .frame(minHeight: DSSize.rowCompact)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
    }

    @ViewBuilder
    private func button(for action: NoticeAction) -> some View {
        switch action.kind {
        case .primary:
            Button(action.title) { run(action) }
                .buttonStyle(.dsPrimary)
                .disabled(!canSubmit)
        case .destructive:
            Button(action.title) { run(action) }
                .buttonStyle(.dsDestructive)
        case .quiet:
            Button { run(action) } label: {
                Text(action.title)
                    .dsText(.headline, weight: .medium, color: DSColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(DSPlainButtonStyle())
        }
    }

    private func run(_ action: NoticeAction) {
        guard action.kind == .quiet || canSubmit else { return }
        let text = fieldText
        fieldFocused = false
        dismiss()
        action.handler(text)
    }
}
