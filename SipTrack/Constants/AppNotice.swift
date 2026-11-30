import SwiftUI
import Combine
import UIKit

// A replacement for `.alert` and `.confirmationDialog`.
//
// The system versions are grey, square, system-font boxes that land on top of a
// dark gold-accented app and look like they belong to a different product. They
// also have a second cost that is easy to miss: each one is a presented UIKit
// controller, so a button inside one cannot open another sheet until it has
// finished dismissing. That is what broke account deletion — the Google
// re-authentication sheet had nowhere to go. A notice drawn inside SwiftUI
// presents nothing, so that whole class of bug disappears with it.
//
// Everything is centred in `NoticeCenter` and hosted in `RootView`, above the
// navigation stack, so a notice covers the navigation bar instead of leaving it
// floating over the dimmed backdrop. A sheet that raises notices hosts them
// too; the newest sheet host on screen draws, and RootView's draws whenever no
// sheet host is on screen (`NoticeHostStack`).

// MARK: - Model

struct NoticeAction: Identifiable {
    enum Kind {
        /// Gold, filled. One per notice.
        case primary
        /// Red, outlined. For anything that destroys something.
        case destructive
        /// Text only. The way out.
        case quiet
    }

    let id = UUID()
    let title: String
    let kind: Kind
    /// Receives what was typed into the notice's field, or "" when it has none.
    let handler: (String) -> Void

    init(_ title: String, kind: Kind = .primary, handler: @escaping () -> Void = {}) {
        self.title = title
        self.kind = kind
        self.handler = { _ in handler() }
    }

    init(_ title: String, kind: Kind = .primary, input handler: @escaping (String) -> Void) {
        self.title = title
        self.kind = kind
        self.handler = handler
    }
}

struct NoticeField {
    let placeholder: String
    let isSecure: Bool
    let keyboardType: UIKeyboardType
    let isValid: (String) -> Bool

    init(
        placeholder: String, isSecure: Bool = true, keyboardType: UIKeyboardType = .default,
        isValid: @escaping (String) -> Bool = { _ in true }
    ) {
        self.placeholder = placeholder
        self.isSecure = isSecure
        self.keyboardType = keyboardType
        self.isValid = isValid
    }
}

struct Notice: Identifiable {
    enum Tone {
        case accent, danger, water, success

        var color: Color {
            switch self {
            case .accent:  AppColors.accent
            case .danger:  AppColors.danger
            case .water:   AppColors.water
            case .success: AppColors.success
            }
        }
    }

    let id = UUID()
    let icon: String
    let tone: Tone
    let title: String
    let message: String?
    let actions: [NoticeAction]
    let field: NoticeField?

    init(
        icon: String,
        tone: Tone = .accent,
        title: String,
        message: String? = nil,
        field: NoticeField? = nil,
        actions: [NoticeAction]
    ) {
        self.icon = icon
        self.tone = tone
        self.title = title
        self.message = message
        self.field = field
        self.actions = actions
    }
}

// MARK: - Hosts

/// The sheet notice hosts on screen, oldest first. Only the newest draws the current
/// notice, so a notice raised in a sheet (the + Drink sheet's "How many milliliters?")
/// is drawn, and its field focused, once, in the sheet. Two copies would each focus
/// their field, and typing could go to the one hidden under the sheet.
///
/// RootView's host never joins: it is the permanent fallback and draws whenever no
/// sheet host is on screen (`rendersOnRoot`), so nothing can push it off the stack and
/// leave a notice, a safety warning included, with nowhere to draw.
nonisolated struct NoticeHostStack {
    private(set) var hosts: [UUID] = []

    /// A sheet host came on screen: it draws notices from now on, over RootView's. One
    /// already listed moves to the top.
    mutating func push(_ host: UUID) {
        hosts.removeAll { $0 == host }
        hosts.append(host)
    }

    /// A sheet host left the screen. Whichever sheet host is newest after it draws (the
    /// one under it when it was on top, the same one when it wasn't), or RootView's once
    /// none is left.
    mutating func pop(_ host: UUID) {
        hosts.removeAll { $0 == host }
    }

    /// This sheet host draws: it is the newest on screen.
    func renders(_ host: UUID) -> Bool {
        hosts.last == host
    }

    /// RootView's host draws: no sheet host is on screen.
    var rendersOnRoot: Bool {
        hosts.isEmpty
    }
}

// MARK: - Centre

@MainActor
final class NoticeCenter: ObservableObject {
    static let shared = NoticeCenter()
    private init() {}

    @Published private(set) var current: Notice?
    /// Which sheet host draws `current`; RootView's when none is on screen.
    @Published private(set) var hosts = NoticeHostStack()

    func show(_ notice: Notice) {
        current = notice
    }

    /// Shows `notice`, then takes it down after `seconds` if it is still the one up. Left
    /// up while VoiceOver runs: reaching its buttons takes longer than that.
    func show(_ notice: Notice, dismissAfter seconds: Double) {
        show(notice)
        guard !UIAccessibility.isVoiceOverRunning else { return }
        let id = notice.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.current?.id == id else { return }
            self.dismiss()
        }
    }

    func dismiss() {
        current = nil
    }

    func hostAppeared(_ host: UUID) {
        hosts.push(host)
    }

    func hostDisappeared(_ host: UUID) {
        hosts.pop(host)
    }
}

// MARK: - Host

extension View {
    /// RootView's host, under every sheet. It never joins `NoticeHostStack`: it draws
    /// whenever no sheet host is on screen, so notices always have somewhere to draw.
    func rootNoticeHost() -> some View {
        modifier(NoticeHost(isRoot: true, isActive: true))
    }

    /// Hosts notices again in a sheet that raises notices of its own. The newest sheet
    /// host on screen draws them, in place of RootView's. `isActive` false hands notices
    /// back early, from a sheet that is closing itself, so a notice raised as it closes
    /// is drawn underneath rather than going down with it.
    func noticeHost(isActive: Bool = true) -> some View {
        modifier(NoticeHost(isRoot: false, isActive: isActive))
    }
}

private struct NoticeHost: ViewModifier {
    /// RootView's host: never in the stack, it draws while the stack is empty.
    let isRoot: Bool
    let isActive: Bool

    @ObservedObject private var center = NoticeCenter.shared
    @StateObject private var registration = NoticeHostRegistration()

    private var hostID: UUID { registration.id }

    private var draws: Bool {
        isRoot ? center.hosts.rendersOnRoot : center.hosts.renders(hostID)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if let notice = center.current, draws {
                        NoticeOverlay(notice: notice)
                            // A new id per notice restarts the field and the
                            // entrance animation when one replaces another.
                            .id(notice.id)
                            .transition(.opacity)
                    }
                }
                // A notice handed from a closing sheet's host to another fades in too.
                .animation(.easeOut(duration: 0.18), value: draws)
            }
            .animation(.easeOut(duration: 0.18), value: center.current?.id)
            .onAppear {
                if isActive && !isRoot { center.hostAppeared(hostID) }
            }
            .onDisappear {
                if !isRoot { center.hostDisappeared(hostID) }
            }
            .onChange(of: isActive) { _, active in
                guard !isRoot else { return }
                if active {
                    center.hostAppeared(hostID)
                } else {
                    center.hostDisappeared(hostID)
                }
            }
    }
}

/// A host's id, for as long as its view lives. Also takes the host out of the stack when
/// that view's state goes, in case `onDisappear` is ever skipped: a host stuck on top
/// would hide every notice, safety warnings included.
private final class NoticeHostRegistration: ObservableObject {
    let id = UUID()

    deinit {
        let hostID = id
        Task { @MainActor in NoticeCenter.shared.hostDisappeared(hostID) }
    }
}

private struct NoticeOverlay: View {
    let notice: Notice

    @State private var fieldText = ""
    @State private var shown = false
    @FocusState private var fieldFocused: Bool

    private var canSubmit: Bool { notice.field?.isValid(fieldText) ?? true }

    /// The way out, if the notice offers one. A backdrop tap uses it, so a
    /// notice with no quiet action cannot be dismissed by accident.
    private var escape: NoticeAction? {
        notice.actions.last { $0.kind == .quiet }
    }

    var body: some View {
        ZStack {
            AppColors.overlay
                .ignoresSafeArea()
                .onTapGesture { if let escape { run(escape) } }

            card
                .scaleEffect(shown ? 1 : 0.94)
                .opacity(shown ? 1 : 0)
                .padding(.horizontal, 32)
        }
        .accessibilityAddTraits(.isModal)
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { shown = true }
            if notice.field != nil { fieldFocused = true }
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(notice.tone.color.opacity(0.12))
                    .frame(width: 60, height: 60)
                Image(systemName: notice.icon)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(notice.tone.color)
            }
            .padding(.top, 26)

            Text(notice.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(AppColors.text)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
                .padding(.horizontal, 24)

            if let message = notice.message {
                Text(message)
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.top, 8)
                    .padding(.horizontal, 24)
            }

            if let field = notice.field {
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
                .padding(13)
                .background(AppColors.surface)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppColors.border, lineWidth: 1))
                .foregroundStyle(AppColors.text)
                .padding(.top, 18)
                .padding(.horizontal, 20)
            }

            VStack(spacing: 10) {
                ForEach(notice.actions) { action in
                    button(for: action)
                }
            }
            .padding(.top, 22)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: 340)
        .premiumCard(radius: 22)
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
    }

    @ViewBuilder
    private func button(for action: NoticeAction) -> some View {
        switch action.kind {
        case .primary:
            Button { run(action) } label: {
                Text(action.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(
                        LinearGradient(
                            colors: [AppColors.accentWarm, AppColors.accent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .cornerRadius(14)
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
            .opacity(canSubmit ? 1 : 0.5)

        case .destructive:
            Button { run(action) } label: {
                Text(action.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppColors.danger)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(AppColors.dangerDim)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(AppColors.danger.opacity(0.45), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

        case .quiet:
            Button { run(action) } label: {
                Text(action.title)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
        }
    }

    /// Dismisses first so the notice is gone before the handler opens anything
    /// of its own — the ordering that the old confirmation dialog got wrong.
    private func run(_ action: NoticeAction) {
        guard action.kind == .quiet || canSubmit else { return }
        let text = fieldText
        fieldFocused = false
        NoticeCenter.shared.dismiss()
        action.handler(text)
    }
}
