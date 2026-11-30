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

// MARK: - Toasts

// A toast is the light cousin of a notice: one line at the bottom of the screen, like
// "Posted" with Undo, that dims nothing, blocks nothing outside itself and goes by
// itself. It has a centre of its own, so a toast never replaces a notice (a safety
// warning above all) and a notice never replaces a toast; RootView hosts toasts under
// its notice host, so a notice always draws over one.

/// A toast's one button, like "Undo".
struct ToastAction {
    let title: String
    let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.title = title
        self.handler = handler
    }
}

struct Toast: Identifiable {
    /// How long a toast stays up unless it is told otherwise.
    nonisolated static let defaultSeconds: TimeInterval = 5

    let id = UUID()
    let icon: String
    let tone: Notice.Tone
    let message: String
    let action: ToastAction?

    init(icon: String, tone: Notice.Tone = .accent, message: String, action: ToastAction? = nil) {
        self.icon = icon
        self.tone = tone
        self.message = message
        self.action = action
    }

    /// What VoiceOver says as the toast goes up. Its button is named, since VoiceOver
    /// focus stays where it was: "Posted. Undo is at the bottom of the screen."
    var spokenText: String {
        guard let action else { return message }
        let sentence = message.hasSuffix(".") ? message : message + "."
        return "\(sentence) \(action.title) is at the bottom of the screen."
    }
}

/// Which toast is up, and until when. The newest wins: a new toast replaces the one up,
/// and gets its own full time. VoiceOver focus on a toast holds it up until focus
/// leaves, when it gets its full time again.
nonisolated struct ToastQueue: Equatable {
    nonisolated struct Entry: Equatable {
        let id: UUID
        let duration: TimeInterval
        /// When it goes; nil while VoiceOver focus holds it.
        var expiresAt: Date?
    }

    private(set) var current: Entry?

    /// The least time a toast stays up while VoiceOver runs. A toast never takes focus,
    /// so reaching its button means swiping to the end of the screen.
    static let voiceOverSeconds: TimeInterval = 20

    /// How long a toast asked to stay up `seconds` stays: at least `voiceOverSeconds`
    /// while VoiceOver runs.
    static func duration(_ seconds: TimeInterval, voiceOverRunning: Bool) -> TimeInterval {
        voiceOverRunning ? max(seconds, voiceOverSeconds) : seconds
    }

    /// Puts toast `id` up for `duration`, in place of any toast already up.
    mutating func show(_ id: UUID, duration: TimeInterval, now: Date) {
        current = Entry(id: id, duration: duration, expiresAt: now.addingTimeInterval(duration))
    }

    /// VoiceOver focus came onto toast `id`: it stays up until focus leaves.
    mutating func focus(_ id: UUID) {
        guard current?.id == id else { return }
        current?.expiresAt = nil
    }

    /// VoiceOver focus left toast `id`: its full time again, from `now`.
    mutating func unfocus(_ id: UUID, now: Date) {
        guard let entry = current, entry.id == id, entry.expiresAt == nil else { return }
        current?.expiresAt = now.addingTimeInterval(entry.duration)
    }

    /// Takes the toast down if its time is up. Returns whether it did.
    @discardableResult
    mutating func expire(now: Date) -> Bool {
        guard let expiresAt = current?.expiresAt, now >= expiresAt else { return false }
        current = nil
        return true
    }

    /// Takes toast `id` down; a newer toast up in its place stays.
    mutating func dismiss(_ id: UUID) {
        if current?.id == id { current = nil }
    }
}

/// How far above the bottom of the screen a toast sits. A screen with a bar along the
/// bottom (the night screen's Water / Food / End Night) claims its bar's height under a key
/// of its own while it is on screen, so a toast never lies over the bar's buttons: a thumb
/// meant for End Night must never land on Undo. The tallest claim wins; with none, the toast
/// sits at the bottom as before.
nonisolated struct ToastInsets: Equatable {
    private var claims: [String: CGFloat] = [:]

    /// The bottom inset toasts get, on top of their usual 8 pt gap.
    var bottom: CGFloat { claims.values.max() ?? 0 }

    /// `key`'s bar is `height` tall; zero or less withdraws the claim.
    mutating func raise(_ key: String, by height: CGFloat) {
        if height > 0 {
            claims[key] = height
        } else {
            claims[key] = nil
        }
    }

    mutating func lower(_ key: String) {
        claims[key] = nil
    }
}

/// When a screen's toast claim goes after the screen has left. A full-screen cover going over
/// a screen counts as leaving it, and the night camera's cover closes the moment a shot is
/// taken, with "Posted · Undo" coming up as it slides away. A claim given up under the camera
/// only came back once the cover had gone, so the toast started at the bottom, over End Night,
/// and jumped up. So the claim stays while a night camera is on screen, and for `grace` after
/// its screen left or a camera was last seen, which outlasts the cover's closing slide. The
/// screen coming back claims again before then; only a screen that really went loses it.
nonisolated struct ToastClaimRelease: Equatable {
    /// How long a claim outlives its screen, or the camera that covered it.
    static let grace: TimeInterval = 1

    /// The last time the claim was known to be needed: its screen leaving, or a night camera
    /// seen on screen since.
    private(set) var lastNeeded: Date

    init(leftAt: Date) {
        lastNeeded = leftAt
    }

    /// Whether the claim goes at `now`. A night camera on screen holds it, and starts the
    /// grace again.
    mutating func isOver(cameraShowing: Bool, now: Date) -> Bool {
        if cameraShowing {
            lastNeeded = now
            return false
        }
        return now.timeIntervalSince(lastNeeded) >= Self.grace
    }
}

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()
    private init() {}

    /// The toast on screen.
    @Published private(set) var current: Toast?
    /// How far up the toast sits: above the bar of the screen on top, if it has one.
    @Published private(set) var bottomInset: CGFloat = 0
    private var queue = ToastQueue()
    private var insets = ToastInsets()
    private var expiry: Task<Void, Never>?
    /// Claims whose screens have left, each waiting to go (`release`).
    private var releases: [String: Task<Void, Never>] = [:]

    /// A screen with a bar `height` tall along the bottom is on screen (`raisesToasts`).
    func raise(_ key: String, by height: CGFloat) {
        cancelRelease(key)
        insets.raise(key, by: height)
        publishInset()
    }

    /// That screen has gone.
    func lower(_ key: String) {
        cancelRelease(key)
        insets.lower(key)
        publishInset()
    }

    /// That screen has left the screen, which a full-screen cover going over it counts as.
    /// Its claim stays while a night camera is on screen and a moment after
    /// (`ToastClaimRelease`), so the toast a shot brings up as the camera closes is already
    /// above the bar; the screen coming back claims again, and one that really went gives
    /// the claim up then.
    func release(_ key: String) {
        cancelRelease(key)
        let leftAt = Date()
        releases[key] = Task { @MainActor [weak self] in
            var release = ToastClaimRelease(leftAt: leftAt)
            while !release.isOver(cameraShowing: NightCameraPresence.isShowing, now: Date()) {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.releases[key] = nil
            self.insets.lower(key)
            self.publishInset()
        }
    }

    private func cancelRelease(_ key: String) {
        releases[key]?.cancel()
        releases[key] = nil
    }

    private func publishInset() {
        let bottom = insets.bottom
        if bottom != bottomInset { bottomInset = bottom }
    }

    /// Puts `toast` up for `seconds` (longer while VoiceOver runs), in place of any toast
    /// already up, and has VoiceOver say it.
    func show(_ toast: Toast, for seconds: TimeInterval = Toast.defaultSeconds) {
        let duration = ToastQueue.duration(seconds, voiceOverRunning: UIAccessibility.isVoiceOverRunning)
        queue.show(toast.id, duration: duration, now: Date())
        current = toast
        scheduleExpiry()
        // Queued behind what VoiceOver is already saying, such as the screen a closing
        // camera lands on, rather than cutting it off.
        UIAccessibility.post(
            notification: .announcement,
            argument: NSAttributedString(
                string: toast.spokenText,
                attributes: [.accessibilitySpeechQueueAnnouncement: true]
            )
        )
    }

    /// Takes toast `id` down, if it is still the one up.
    func dismiss(_ id: UUID) {
        queue.dismiss(id)
        publish()
    }

    /// Takes down whatever toast is up (signing out).
    func dismissAll() {
        if let id = queue.current?.id { queue.dismiss(id) }
        publish()
    }

    /// The toast's button: the toast goes first, then the handler runs.
    func run(_ action: ToastAction, of id: UUID) {
        dismiss(id)
        action.handler()
    }

    /// VoiceOver focus came onto toast `id`, or left it.
    func setFocused(_ focused: Bool, on id: UUID) {
        if focused {
            queue.focus(id)
        } else {
            queue.unfocus(id, now: Date())
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard let expiresAt = queue.current?.expiresAt else { return }
        expiry = Task { @MainActor [weak self] in
            let wait = expiresAt.timeIntervalSinceNow
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
            }
            guard !Task.isCancelled, let self else { return }
            if self.queue.expire(now: Date()) {
                self.publish()
            } else {
                // Woke a moment early: wait out the rest.
                self.scheduleExpiry()
            }
        }
    }

    private func publish() {
        if queue.current == nil && current != nil { current = nil }
    }
}

extension View {
    /// RootView's toast host: the toast at the bottom, above the home indicator, over the
    /// app but under the notice host, so a notice always covers it.
    func toastHost() -> some View {
        modifier(ToastHost())
    }

    /// Holds toasts above a bar `height` tall along the bottom of this screen, with their
    /// usual 8 pt gap, while this screen is on screen and `active`. A night camera covering
    /// the screen keeps the claim (`ToastClaimRelease`).
    func raisesToasts(by height: CGFloat, active: Bool = true) -> some View {
        modifier(ToastRaiser(height: active ? height : 0))
    }
}

private struct ToastHost: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                toastLayer
            }
    }

    private var toastLayer: some View {
        let raised = center.bottomInset > 0
        return ZStack {
            if let toast = center.current {
                ToastView(toast: toast)
                    // A new id per toast: the newest comes in as the one it replaces goes.
                    .id(toast.id)
                    .transition(transition(raised: raised))
            }
        }
        .padding(.bottom, center.bottomInset)
        .animation(appearAnimation, value: center.current?.id)
        // A bar coming or going under a toast that is up (the night screen coming back,
        // Nights and Social switching) moves it there rather than making it jump.
        .animation(moveAnimation, value: center.bottomInset)
    }

    private var appearAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.86)
    }

    private var moveAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.9)
    }

    /// From the bottom edge; above a bar it rises a little and fades in instead, so it never
    /// slides across the bar's buttons.
    private func transition(raised: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        if raised { return AnyTransition.offset(y: 12).combined(with: .opacity) }
        return AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }
}

/// Claims a bottom inset for toasts while the screen is on screen (`raisesToasts`).
private struct ToastRaiser: ViewModifier {
    let height: CGFloat
    @State private var key = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onAppear {
                ToastCenter.shared.raise(key, by: height)
            }
            .onChange(of: height) { _, now in
                ToastCenter.shared.raise(key, by: now)
            }
            // Not lowered at once: the night camera's full-screen cover going over this
            // screen counts as leaving it, and the toast its shot brings up must start
            // above the bar, not jump up from over it once the cover has gone.
            .onDisappear {
                ToastCenter.shared.release(key)
            }
    }
}

/// One toast: no backdrop, so the screen around it keeps working. Built from small pieces
/// so no one expression is left for the type checker to drown in.
private struct ToastView: View {
    let toast: Toast

    /// Which part of the toast VoiceOver is on.
    nonisolated private enum Focus: Hashable {
        case message
        case action
    }

    @AccessibilityFocusState private var focus: Focus?

    var body: some View {
        card
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            // Up for as long as VoiceOver is on it.
            .onChange(of: focus) { _, now in
                focusMoved(to: now)
            }
    }

    private var hasAction: Bool {
        if case .some = toast.action { return true }
        return false
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }

    private var card: some View {
        row
            .padding(.leading, 16)
            .padding(.trailing, hasAction ? 4 : 16)
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .background { cardShape.fill(AppColors.surface) }
            .overlay { cardBorder }
            .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }

    private var cardBorder: some View {
        cardShape
            .strokeBorder(AppColors.border, lineWidth: 1)
            .allowsHitTesting(false)
    }

    private var row: some View {
        HStack(spacing: 10) {
            icon
            messageText
            actionButton
        }
    }

    private var icon: some View {
        Image(systemName: toast.icon)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(toast.tone.color)
            .accessibilityHidden(true)
    }

    private var messageText: some View {
        Text(toast.message)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityFocused($focus, equals: Focus.message)
            .modifier(ToastMagicTap(perform: magicTap))
    }

    @ViewBuilder
    private var actionButton: some View {
        if let action = toast.action {
            Button {
                runAction()
            } label: {
                actionLabel(action.title)
            }
            .buttonStyle(.plain)
            .accessibilityFocused($focus, equals: Focus.action)
            .modifier(ToastMagicTap(perform: magicTap))
        }
    }

    private func actionLabel(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.accent)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// The magic tap for both parts: the button's handler, or nothing when there is none.
    private var magicTap: (() -> Void)? {
        guard hasAction else { return nil }
        return { runAction() }
    }

    private func focusMoved(to now: Focus?) {
        let focused: Bool
        switch now {
        case .some: focused = true
        case .none: focused = false
        }
        ToastCenter.shared.setFocused(focused, on: toast.id)
    }

    /// The toast's button: a tap, or a magic tap (two-finger double tap) with VoiceOver
    /// anywhere on the toast.
    private func runAction() {
        guard let action = toast.action else { return }
        ToastCenter.shared.run(action, of: toast.id)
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
