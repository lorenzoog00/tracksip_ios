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
// warning above all) and a notice never replaces a toast. Toasts draw in a window of
// their own over the app's (`ToastWindow`), so one shows over any sheet or cover; no
// toast draws while a notice is up (`ToastLayering`), so a notice always covers one.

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

    let id: UUID
    let icon: String
    let tone: Notice.Tone
    let message: String
    let action: ToastAction?

    init(id: UUID = UUID(), icon: String, tone: Notice.Tone = .accent, message: String,
         action: ToastAction? = nil) {
        self.id = id
        self.icon = icon
        self.tone = tone
        self.message = message
        self.action = action
    }

    /// The same toast, same id, without its button: what draws over a sheet or a cover,
    /// where a tap meant for the screen under it must never land on Undo.
    func withoutAction() -> Toast {
        Toast(id: id, icon: icon, tone: tone, message: message, action: nil)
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

/// Whether the toast up draws. Toasts draw in a window over the app's own, and notices and
/// the update wall draw in the app's window, under it, where a toast would sit on top of
/// them. So no toast draws while a notice (a safety warning above all) or the update wall is
/// up; one still up when it goes comes back. Nor over a full-screen ad: nothing of the app's
/// may cover one.
nonisolated enum ToastLayering {
    static func draws(noticeUp: Bool, walled: Bool, adUp: Bool = false) -> Bool {
        !noticeUp && !walled && !adUp
    }
}

/// Which touches the toast window takes: only those on the toast's card, so End Night, a
/// sheet or the camera's shutter under the rest of the window keep working. Anything
/// presented from the window itself, by code that went looking for the topmost window,
/// takes them all, so it is never left on screen and untouchable. While the app has a sheet
/// or a cover up (`appPresenting`), the toast takes none: a tap meant for the camera's Swap,
/// a Food tile or a drink row must never land on Undo, which isn't drawn then either.
nonisolated enum ToastTouches {
    static func taken(at point: CGPoint, card: CGRect?, presenting: Bool,
                      appPresenting: Bool = false) -> Bool {
        if presenting { return true }
        if appPresenting { return false }
        guard let card else { return false }
        return card.contains(point)
    }
}

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    private init() {
        noticeWatch = NoticeCenter.shared.$current
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] up in
                self?.noticeUp = up
                self?.publishDrawn()
            }
    }

    /// The toast on screen: the one up, unless a notice or the update wall covers it.
    @Published private(set) var current: Toast?
    /// The app has a sheet or a cover up under the toast: it draws without its button and
    /// takes no touches (`ToastTouches`). Watched only while a toast is drawn.
    @Published private(set) var overPresentation = false
    private var presentationWatch: Task<Void, Never>?
    /// How far up the toast sits: above the bar of the screen on top, if it has one.
    @Published private(set) var bottomInset: CGFloat = 0
    /// The toast up, drawn or not.
    private var up: Toast?
    private var noticeUp = false
    private var walled = false
    private var adUp = false
    private var noticeWatch: AnyCancellable?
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
        up = toast
        publishDrawn()
        scheduleExpiry()
        // Queued behind what VoiceOver is already saying, such as the screen a closing
        // camera lands on, rather than cutting it off. Over a sheet or the camera the toast
        // has no button, so its button isn't named either.
        let spoken = ToastWindow.appIsPresenting ? toast.withoutAction().spokenText : toast.spokenText
        UIAccessibility.post(
            notification: .announcement,
            argument: NSAttributedString(
                string: spoken,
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

    /// The update wall is up, or has gone (RootView). No toast draws over it.
    func setWalled(_ walled: Bool) {
        self.walled = walled
        publishDrawn()
    }

    /// A full-screen ad is up, or has gone (AdManager). No toast draws over it.
    func setFullScreenAd(_ up: Bool) {
        adUp = up
        publishDrawn()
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
        if queue.current == nil { up = nil }
        publishDrawn()
    }

    /// Puts on screen the toast that draws now (`ToastLayering`). The window comes up first,
    /// so a toast comes in on a window already on screen.
    private func publishDrawn() {
        let drawn = ToastLayering.draws(noticeUp: noticeUp, walled: walled, adUp: adUp) ? up : nil
        guard drawn?.id != current?.id else { return }
        ToastWindow.setDrawing(drawn != nil)
        // Known before the toast's first frame, so one raised over a sheet or the camera
        // never shows its Undo, even for a frame.
        if drawn != nil {
            let presenting = ToastWindow.appIsPresenting
            if overPresentation != presenting { overPresentation = presenting }
        }
        current = drawn
        watchPresentation(drawn != nil)
    }

    /// While a toast is drawn, follows whether the app has a sheet or a cover up, a few
    /// times a second: the camera opening over a "Posted · Undo" takes its button away.
    private func watchPresentation(_ on: Bool) {
        presentationWatch?.cancel()
        presentationWatch = nil
        guard on else {
            if overPresentation { overPresentation = false }
            return
        }
        presentationWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let presenting = ToastWindow.appIsPresenting
                if let self, self.overPresentation != presenting {
                    self.overPresentation = presenting
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

extension View {
    /// RootView's toast host: puts the toast window (`ToastWindow`) on RootView's window
    /// scene, so toasts draw at the bottom, above the home indicator, over the whole app,
    /// sheets and covers included, and never over a notice (`ToastLayering`).
    func toastHost() -> some View {
        background {
            ToastWindowAnchor()
                .accessibilityHidden(true)
        }
    }

    /// Holds toasts above a bar `height` tall along the bottom of this screen, with their
    /// usual 8 pt gap, while this screen is on screen and `active`. A night camera covering
    /// the screen keeps the claim (`ToastClaimRelease`); with `releaseAtOnce` (the camera's
    /// own claim) it goes the moment the screen does.
    func raisesToasts(by height: CGFloat, active: Bool = true, releaseAtOnce: Bool = false) -> some View {
        modifier(ToastRaiser(height: active ? height : 0, releaseAtOnce: releaseAtOnce))
    }
}

// MARK: - Toast window

/// The window toasts draw in, over the app's own window, so a toast shows over whatever is
/// presented: a sheet, a full-screen cover such as the night camera, or a controller UIKit
/// presented (the lock-screen camera). Hosted in RootView, a toast raised while a sheet or
/// cover was up drew under it and was gone by the time it closed: photo 1 turned down while
/// the camera was open for photo 2, or "Couldn't post" behind a comment sheet.
///
/// Chosen over a host in every sheet and cover with only the newest drawing, the way notices
/// work: that needs a host added to each sheet and cover, now and in future, cannot reach a
/// controller UIKit presents, and leaves the toast a shot brings up in the closing camera's
/// host, sliding away with it, until that host has gone.
///
/// The window passes every touch outside the toast's card through to the app
/// (`ToastTouches`), never becomes key, so the app's window stays the one things are
/// presented from (`PresentationAnchor`), and is hidden whenever no toast is drawn, so with
/// no toast up the app works exactly as it would without it.
@MainActor
private enum ToastWindow {
    private static var window: ToastPassthroughWindow?
    private static var hiding: Task<Void, Never>?

    /// How long the window stays up after its toast goes: its way out plays first.
    private static let hideDelay: Duration = .milliseconds(800)

    /// Puts the window on `scene` (RootView's `toastHost`); once per scene.
    static func install(on scene: UIWindowScene) {
        if let window, window.windowScene === scene { return }
        window?.isHidden = true
        let fresh = ToastPassthroughWindow(windowScene: scene)
        // Over the app's window, under the status bar, alerts and the keyboard.
        fresh.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        fresh.backgroundColor = .clear
        fresh.overrideUserInterfaceStyle = .dark
        let controller = ToastHostingController(rootView: ToastLayer())
        controller.view.backgroundColor = .clear
        fresh.rootViewController = controller
        // Not `makeKeyAndVisible`: the app's window stays key. Shown for a moment even with
        // no toast up, so the layer has drawn once with none and the first toast comes in
        // with its transition rather than popping up.
        fresh.isHidden = false
        window = fresh
        setDrawing(ToastCenter.shared.current != nil)
    }

    /// A toast is drawn, or none is. Up at once for one; down a moment after the last goes.
    static func setDrawing(_ drawing: Bool) {
        hiding?.cancel()
        hiding = nil
        guard let window else { return }
        if drawing {
            if window.isHidden {
                window.isHidden = false
                window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
            }
            return
        }
        window.cardFrame = nil
        hiding = Task { @MainActor in
            try? await Task.sleep(for: ToastWindow.hideDelay)
            guard !Task.isCancelled, let window = ToastWindow.window else { return }
            // Something presented from this window stays where it can be used.
            guard window.rootViewController?.presentedViewController == nil else { return }
            window.isHidden = true
        }
    }

    /// Toast `id`'s card is at `frame`, in window coordinates: the only place the window
    /// takes touches.
    static func cardMoved(to frame: CGRect, of id: UUID) {
        guard ToastCenter.shared.current?.id == id else { return }
        window?.cardFrame = frame
    }

    /// The app's own window has a sheet or a cover up that isn't on its way out.
    static var appIsPresenting: Bool {
        appIsPresenting(in: window?.windowScene)
    }

    static func appIsPresenting(in scene: UIWindowScene?) -> Bool {
        guard let scene else { return false }
        let appWindows = scene.windows.filter { !($0 is ToastPassthroughWindow) }
        let appWindow = appWindows.first { $0.isKeyWindow }
            ?? appWindows.first { $0.windowLevel == .normal }
        guard let presented = appWindow?.rootViewController?.presentedViewController else {
            return false
        }
        return !presented.isBeingDismissed
    }
}

/// Takes touches only on the toast's card (`ToastTouches`), and never becomes key.
private final class ToastPassthroughWindow: UIWindow {
    /// The toast's card, in this window's coordinates; nil with none drawn.
    var cardFrame: CGRect?

    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let presenting = rootViewController?.presentedViewController != nil
        let appPresenting = ToastWindow.appIsPresenting(in: windowScene)
        guard ToastTouches.taken(at: point, card: cardFrame, presenting: presenting,
                                 appPresenting: appPresenting) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// The toast window's controller. A window shown over the app's can take the status bar
/// over, so this one answers with what the app's own window would: hidden under the night
/// camera, shown and light everywhere else.
private final class ToastHostingController: UIHostingController<ToastLayer> {
    override var prefersStatusBarHidden: Bool {
        guard var owner = appStatusBarOwner else { return false }
        while let child = owner.childForStatusBarHidden { owner = child }
        return owner.prefersStatusBarHidden
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard var owner = appStatusBarOwner else { return .lightContent }
        while let child = owner.childForStatusBarStyle { owner = child }
        return owner.preferredStatusBarStyle
    }

    /// The controller in the app's window that decides the status bar: the topmost one
    /// presented full screen (a sheet leaves it to the one under it), or the root. One on its
    /// way out no longer counts, so the status bar comes back as the camera closes.
    private var appStatusBarOwner: UIViewController? {
        guard let scene = view.window?.windowScene else { return nil }
        let appWindows = scene.windows.filter { !($0 is ToastPassthroughWindow) }
        let appWindow = appWindows.first { $0.isKeyWindow }
            ?? appWindows.first { $0.windowLevel == .normal }
        guard let root = appWindow?.rootViewController else { return nil }
        var owner = root
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
            let fullScreen = presented.modalPresentationStyle == .fullScreen
                || presented.modalPresentationStyle == .overFullScreen
            if fullScreen || presented.modalPresentationCapturesStatusBarAppearance {
                owner = presented
            }
        }
        return owner
    }
}

/// An empty view in RootView that finds RootView's window scene and puts the toast window
/// on it.
private struct ToastWindowAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> ToastWindowAnchorView {
        let view = ToastWindowAnchorView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ToastWindowAnchorView, context: Context) {}
}

private final class ToastWindowAnchorView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let scene = window?.windowScene else { return }
        ToastWindow.install(on: scene)
    }
}

/// What the toast window draws: the toast on screen at the bottom, above the home indicator
/// and above the bar of the screen under it, if that screen has one.
private struct ToastLayer: View {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        toastStack
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .environment(\.colorScheme, .dark)
    }

    private var toastStack: some View {
        let raised = center.bottomInset > 0
        return ZStack {
            if let toast = center.current {
                // Over a sheet or a cover: no button to land a stray tap on.
                ToastView(toast: center.overPresentation ? toast.withoutAction() : toast)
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
    /// The claim goes with the screen (the camera's own): nothing it leaves needs it.
    var releaseAtOnce = false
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
            // above the bar, not jump up from over it once the cover has gone. The camera's
            // own claim is the exception: the screen under it doesn't have its controls.
            .onDisappear {
                if releaseAtOnce {
                    ToastCenter.shared.lower(key)
                } else {
                    ToastCenter.shared.release(key)
                }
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
    /// Where the card is in the toast window: the only place the window takes touches.
    @State private var cardFrame: CGRect = .zero
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the button goes under the message: side by side, a whole
    /// "Undo" left the message too little room, and "Posted" broke as "Post-ed".
    private var stacksAction: Bool { hasAction && dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        card
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                cardFrame = frame
            }
            .onChange(of: cardFrame, initial: true) { _, frame in
                ToastWindow.cardMoved(to: frame, of: toast.id)
            }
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

    /// A compact pill as tall as its button, 44 pt; a message that wraps keeps its round ends.
    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
    }

    /// The card's fill, the hub dock's dark grey.
    private static let fill = Color(hex: "#1C1C26")

    /// Just as wide as what it says, centred, rather than across the screen.
    private var card: some View {
        row
            .padding(.leading, 14)
            .padding(.trailing, hasAction && !stacksAction ? 6 : 16)
            .frame(minHeight: 44)
            .background { cardShape.fill(Self.fill) }
            .overlay { cardBorder }
            .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
    }

    private var cardBorder: some View {
        cardShape
            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var row: some View {
        if stacksAction {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    icon
                    messageText
                }
                actionButton
                    // Its word lines up with the icon on the left edge, its 44 pt target intact.
                    .padding(.leading, -12)
            }
        } else {
            HStack(spacing: 12) {
                icon
                messageText
                actionButton
            }
        }
    }

    private var icon: some View {
        Image(systemName: toast.icon)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(toast.tone.color)
            .accessibilityHidden(true)
    }

    private var messageText: some View {
        Text(toast.message)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.text)
            .fixedSize(horizontal: false, vertical: true)
            // Room above and below a message that wraps; one line sits in the 44 pt pill.
            .padding(.vertical, 11)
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
            // First to get its room in the row; the message takes what is left.
            .layoutPriority(1)
            .accessibilityFocused($focus, equals: Focus.action)
            .modifier(ToastMagicTap(perform: magicTap))
        }
    }

    /// Never cut short ("U…"): the button keeps its whole width, and the message wraps
    /// beside it instead.
    private func actionLabel(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppColors.accent)
            .lineLimit(1)
            .fixedSize()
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
