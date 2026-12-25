import SwiftUI
import Combine

// The notice on screen lives in `NoticeCenter` and is drawn by RootView's host, above the
// navigation stack, so it covers the navigation bar instead of leaving it floating over the
// scrim. A sheet that raises notices hosts them too: the newest sheet host on screen draws,
// and RootView's whenever no sheet host is on screen (`NoticeHostStack`).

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
                    // One scrim for as long as any notice is up, not one per card, so the
                    // backdrop doesn't blink as a notice replaces another.
                    if center.current != nil, draws {
                        DSColor.scrim.ignoresSafeArea().transition(.opacity)
                    }
                    if let notice = center.current, draws {
                        NoticeCard(notice: notice) { center.dismiss() }
                            // A new id per notice restarts the field and the
                            // entrance animation when one replaces another.
                            .id(notice.id)
                            .transition(.opacity)
                            // Over the scrim on its way out too.
                            .zIndex(1)
                    }
                }
                // A notice handed from a closing sheet's host to another fades in too. On the
                // notice alone: on the screen under it, whatever changed with it moved as well.
                .animation(DSMotion.fade, value: draws)
                .animation(DSMotion.fade, value: center.current?.id)
            }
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
