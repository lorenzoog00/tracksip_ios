import Combine
import Foundation
import SwiftUI
import UIKit

// MARK: - What the bar does

/// What a tap on one of the bar's tabs does.
nonisolated enum AppTabTap: Equatable {
    /// Another tab: it comes to the front, where it was left.
    case select
    /// The tab already on screen, tapped again (`AppTabReselect`).
    case reselect

    static func action(tapped: AppTab, selected: AppTab) -> AppTabTap {
        tapped == selected ? .reselect : .select
    }
}

/// A finger on the bar, from coming down to letting go. The bar has this one touch for taps
/// and slides alike, as a system tab bar does: the tabs used to be buttons of their own under
/// the slide, and after a quick slide to the next tab the first tab's button could still take
/// the release, so nothing changed.
nonisolated struct AppTabBarTouch: Equatable {
    /// Where along the bar it came down, and when.
    let startX: CGFloat
    let startedAt: Date
    private(set) var x: CGFloat
    /// It has moved along the bar, so it is no tap.
    private(set) var slid = false

    init(x: CGFloat, at time: Date) {
        startX = x
        startedAt = time
        self.x = x
    }

    mutating func move(to newX: CGFloat) {
        x = newX
        if abs(newX - startX) > AppTabBarLayout.slideDistance { slid = true }
    }

    /// The slot letting go now picks, with the tab in slot `open` on screen and the finger
    /// moving at `speed` points a second along the bar.
    func slot(open: Int, speed: CGFloat = 0, barWidth: CGFloat) -> Int {
        AppTabBarLayout.slot(from: startX, to: x, speed: speed, open: open, barWidth: barWidth)
    }

    /// How fast it leaves the bar: as `measured`, or for a touch that comes and goes in a
    /// moment its average if that is faster, since so few samples can measure next to nothing.
    func speed(measured: CGFloat, at time: Date) -> CGFloat {
        let elapsed = time.timeIntervalSince(startedAt)
        guard elapsed > 0, elapsed < AppTabBarLayout.flickTime else { return measured }
        let average = (x - startX) / CGFloat(elapsed)
        return abs(average) > abs(measured) ? average : measured
    }

    /// Letting go now is a plain tap: no slide, and no resting on the bar for a look.
    func isTap(at time: Date) -> Bool {
        !slid && time.timeIntervalSince(startedAt) < AppTabBarLayout.tapLimit
    }
}

/// What letting go of the bar picks.
nonisolated enum AppTabBarPick: Equatable {
    case tab(AppTab)
    case center
    /// The tab already open, after a slide or a rest: only a tap goes back to its root.
    case nothing

    static func pick(slot: Int, selected: AppTab, isTap: Bool) -> AppTabBarPick {
        guard AppTabBarLayout.tabs.indices.contains(slot) else { return .nothing }
        guard let tab = AppTabBarLayout.tabs[slot] else { return .center }
        return tab == selected && !isTap ? .nothing : .tab(tab)
    }
}

/// The tab on screen tapped again, as a system tab bar does: back to the root of its stack,
/// or, already there, back to the top.
nonisolated enum AppTabReselect: Equatable {
    case popToRoot
    case scrollToTop
    /// Social's feed does both itself (`Router.socialReselect`).
    case feedToTop

    static func action(for tab: AppTab, atRoot: Bool) -> AppTabReselect {
        if tab == .social { return .feedToTop }
        return atRoot ? .scrollToTop : .popToRoot
    }
}

/// The round button in the middle of the bar: an action, not a tab.
nonisolated enum AppTabBarCenter: Equatable {
    /// A night is running, incognito included: a white disc with a black camera, opening the
    /// night camera.
    case camera
    /// No night: a gold disc with a black moon, opening the New Night sheet.
    case startNight

    static func `for`(nightRunning: Bool) -> AppTabBarCenter {
        nightRunning ? .camera : .startNight
    }

    var symbol: String {
        switch self {
        case .camera: return "camera"
        case .startNight: return "moon.fill"
        }
    }

    /// Its name for VoiceOver and the Large Content Viewer; the disc has no label.
    var label: String {
        switch self {
        case .camera: return "Take a photo"
        case .startNight: return "Start a night"
        }
    }

    /// VoiceOver's hint on the camera: "Photos stay on your phone" on an incognito night or
    /// without a username, where nothing posts; empty when the photo posts.
    static func cameraHint(isIncognito: Bool, hasUsername: Bool) -> String {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) ? "" : "Photos stay on your phone"
    }
}

/// What tapping the centre does. Tracking a night needs an account, so signed out the moon
/// leads to Create Account; while a stored session is still coming back at launch it does
/// nothing, rather than send someone signed in to sign-up.
nonisolated enum AppTabBarCenterTap: Equatable {
    case camera
    case newNight
    case createAccount
    case waitForSession

    static func action(signedIn: Bool, restoringSession: Bool, nightRunning: Bool) -> AppTabBarCenterTap {
        if signedIn { return nightRunning ? .camera : .newNight }
        return restoringSession ? .waitForSession : .createAccount
    }

    /// VoiceOver's hint on the moon while it leads to Create Account.
    static let createAccountHint = "Create an account first"
}

/// Nights' stack for the centre's Create Account: sign-up alone, unless sign-up or sign-in is
/// already the screen on it (signed out, they are the only screens Nights' root pushes).
/// `nil` leaves the stack as it is, so a second tap never pushes it twice.
enum AppTabBarAccountRoute {
    static func path(from current: NavigationPath) -> NavigationPath? {
        for signUp in [true, false] {
            var only = NavigationPath()
            only.append(Route.auth(signUp: signUp))
            if current == only { return nil }
        }
        var signUpOnly = NavigationPath()
        signUpOnly.append(Route.auth(signUp: true))
        return signUpOnly
    }
}

/// The Search tab's root: tracking and friends both need an account, and adding someone needs
/// a username, so Search asks for those first instead of failing every query.
/// While the stored session is still coming back at launch, or before the profile has loaded
/// (offline at a cold start, say), it shows the search: a missing profile is not "no
/// username" yet, and a spinner there would be the tab's only content.
nonisolated enum SearchTabStage: Equatable {
    case search
    case createAccount
    case chooseUsername

    static func stage(signedIn: Bool, restoringSession: Bool, profileLoaded: Bool,
                      hasUsername: Bool) -> SearchTabStage {
        guard signedIn else { return restoringSession ? .search : .createAccount }
        return profileLoaded && !hasUsername ? .chooseUsername : .search
    }
}

/// The centre's New Night sheet or camera, from presenting until fully gone, so screens
/// elsewhere can wait for it (Social's tapped activity push, friend link and phone prompt),
/// and a way to close them when something arrives that must show (`closeAll`).
@MainActor
final class AppTabBarCovers: ObservableObject {
    static let shared = AppTabBarCovers()

    /// Up, or still on its way down.
    @Published private(set) var up = false
    /// Bumped by `closeAll`; the host closes its sheet and camera on each.
    @Published private(set) var closeRequests = 0

    /// `internal` for tests, which make their own.
    init() {}

    func report(up: Bool) {
        if self.up != up { self.up = up }
    }

    func closeAll() {
        closeRequests &+= 1
    }
}

/// The tabs' names, icons and VoiceOver labels.
nonisolated enum AppTabBarText {
    static func title(_ tab: AppTab) -> String {
        switch tab {
        case .social: return "Social"
        case .home: return "Nights"
        case .search: return "Search"
        case .settings: return "Settings"
        }
    }

    /// Settings shows my avatar instead once there is a profile.
    static func symbol(_ tab: AppTab) -> String {
        switch tab {
        case .social: return "person.2.fill"
        case .home: return "moon.stars.fill"
        case .search: return "magnifyingglass"
        case .settings: return "person.crop.circle"
        }
    }

    /// The name, and what its badge or dot says. Social's count is the activity bell's.
    static func label(_ tab: AppTab, unseenActivity: Int, friendsOut: Bool, nightRunning: Bool) -> String {
        switch tab {
        case .social:
            if unseenActivity > 0 { return "Social, \(unseenActivity) new" }
            if friendsOut { return "Social, friends out now" }
            return "Social"
        case .home:
            return nightRunning ? "Nights, night running" : "Nights"
        case .search, .settings:
            return title(tab)
        }
    }
}

/// The bar's measurements.
nonisolated enum AppTabBarLayout {
    /// The capsule's height.
    static let height: CGFloat = 64
    /// How far above the bar the page fades out (`AppTabBarBackdrop`).
    static let fadeHeight: CGFloat = 28
    /// From each side of the screen.
    static let sideInset: CGFloat = 16
    /// The centre button, inside the capsule like the tabs.
    static let centerSize: CGFloat = 48
    /// The post-drink ring round the camera (`PhotoNudgeRing`), and how far its soft ring
    /// breathes out: both stay inside the capsule's height.
    static let cameraRingSize: CGFloat = 56
    static let cameraRingPulse: CGFloat = 1.12
    /// The centre button with its name under it.
    static let namedCenterSize: CGFloat = 34

    /// Between the bar and the bottom of the safe area: just clear of a home indicator,
    /// whose own room already lifts the bar off the edge; 12 pt on a phone with a Home
    /// button, where the safe area ends at the edge of the screen.
    static func bottomMargin(overHomeIndicator: Bool) -> CGFloat {
        overHomeIndicator ? 4 : 12
    }

    /// The room toasts keep above the bottom of the safe area while the bar shows: the bar,
    /// its centre button and nudge ring inside it, and the margin under it.
    static func toastRoom(margin: CGFloat) -> CGFloat {
        height + margin
    }

    /// The tabs' names follow Dynamic Type up to xxxLarge; at the accessibility sizes only
    /// the icons show, each named for VoiceOver and the Large Content Viewer.
    static func showsLabels(at size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    /// How long a finger rests on the centre before the lens comes up there; on a tab it
    /// comes up at once.
    static let lensHold: TimeInterval = 0.25
    /// A touch let go within this, without sliding, is a tap.
    static let tapLimit: TimeInterval = 0.4
    /// How far along the bar a finger goes before it is sliding.
    static let slideDistance: CGFloat = 12
    /// A slide let go at this many points a second or more is a flick.
    static let flickSpeed: CGFloat = 200
    /// A slide over within this is fast enough to judge by its average speed.
    static let flickTime: TimeInterval = 0.25
    /// How long the lens takes to land on the tab before it is the pill again.
    static let lensLanding: TimeInterval = 0.16
    /// Letting go further above the bar than this picks nothing.
    static let reach: CGFloat = 120
    /// The bar's own padding at each end of its slots.
    static let rowPadding: CGFloat = 6
    /// What is in each slot, left to right; nil is the centre.
    static let tabs: [AppTab?] = [.social, .home, nil, .search, .settings]
    static let centerSlot = 2
    static var slots: Int { tabs.count }

    static func slotWidth(barWidth: CGFloat) -> CGFloat {
        max(0, barWidth - 2 * rowPadding) / CGFloat(slots)
    }

    /// The slot under a finger at `x` along the bar: 0 and 1 are Social and Nights, 2 the
    /// centre, 3 and 4 Search and Settings. A finger past either end stays on the last one.
    static func slot(at x: CGFloat, barWidth: CGFloat) -> Int {
        let width = slotWidth(barWidth: barWidth)
        guard width > 0 else { return 0 }
        return min(slots - 1, max(0, Int((x - rowPadding) / width)))
    }

    /// The slot a slide from `start` is on: the one under the finger.
    ///
    /// Sliding off the open tab takes less. A flick (`speed`) goes to the tab beside however
    /// short it is, and a slower slide once it is a little past the middle. Neither does the
    /// centre by itself: it starts a night or opens the camera, so a flick goes past it to
    /// the next tab and a slide has to reach it. From any other tab nothing is guessed, or a
    /// tap that slips would open the wrong one.
    static func slot(from start: CGFloat, to x: CGFloat, speed: CGFloat = 0, open: Int,
                     barWidth: CGFloat) -> Int {
        let under = slot(at: x, barWidth: barWidth)
        guard slot(at: start, barWidth: barWidth) == open else { return under }
        let moved = x - start
        let step = moved > 0 ? 1 : -1
        let along = CGFloat(step)

        if abs(moved) > slideDistance, speed * along >= flickSpeed {
            var next = under == open ? open + step : under
            if next == centerSlot { next += step }
            return tabs.indices.contains(next) ? next : under
        }

        let width = slotWidth(barWidth: barWidth)
        let pastMiddle = (x - slotCenter(open, barWidth: barWidth)) * along
        let next = open + step
        guard under == open, next != centerSlot, tabs.indices.contains(next),
              abs(moved) >= width * 0.3, pastMiddle >= width * 0.2 else { return under }
        return next
    }

    static func slot(of tab: AppTab) -> Int {
        tabs.firstIndex(of: tab) ?? 0
    }

    /// The middle of a slot, along the bar.
    static func slotCenter(_ slot: Int, barWidth: CGFloat) -> CGFloat {
        rowPadding + (CGFloat(slot) + 0.5) * slotWidth(barWidth: barWidth)
    }

    /// Whether a finger `y` down from the bar's top is still close enough to pick.
    static func reaches(y: CGFloat) -> Bool {
        y > -reach
    }

    /// The pill behind the open tab, as far from the bar's edges all round.
    static func pillSize(barWidth: CGFloat) -> CGSize {
        CGSize(width: slotWidth(barWidth: barWidth), height: height - 2 * rowPadding)
    }

    /// The lens: a little wider than a slot and taller than the bar.
    static func lensSize(barWidth: CGFloat) -> CGSize {
        CGSize(width: slotWidth(barWidth: barWidth) + 14, height: height + 10)
    }

    /// The lens's left edge along the bar: centred on the finger, stopping just past either
    /// end of the bar.
    static func lensX(at fingerX: CGFloat, barWidth: CGFloat) -> CGFloat {
        let width = lensSize(barWidth: barWidth).width
        return min(max(fingerX - width / 2, -4), barWidth - width + 4)
    }

    /// The room a page still needs at its end to stop where the bar starts, given where its
    /// safe area ends down the screen (`endsAboveAppTabBar`). None while the bar is hidden.
    static func missingRoom(pageBottom: CGFloat?, barTop: CGFloat?) -> CGFloat {
        guard let pageBottom, let barTop else { return 0 }
        return max(0, pageBottom - barTop)
    }

    /// The bar shows unless a screen has hidden it (`hidesAppTabBar`) or the keyboard is up:
    /// it never rides above the keyboard.
    static func shows(hiddenByScreen: Bool, keyboardUp: Bool) -> Bool {
        !hiddenByScreen && !keyboardUp
    }
}

// MARK: - Screens that hide the bar

/// The screens hiding the bar right now, by key (`hidesAppTabBar`).
nonisolated struct AppTabBarClaims: Equatable {
    private var keys: Set<String> = []

    var hidesBar: Bool { !keys.isEmpty }

    func holds(_ key: String) -> Bool {
        keys.contains(key)
    }

    mutating func hide(_ key: String) {
        keys.insert(key)
    }

    mutating func release(_ key: String) {
        keys.remove(key)
    }
}

/// When a screen's claim goes after the screen has left. A full-screen cover going over a
/// screen counts as leaving it, and the night camera's cover closes back onto the night
/// screen: the bar must not come up under the camera and drop again as it closes, moving the
/// night screen under it. So a night camera on screen holds the claim, and it goes `grace`
/// after its screen left or a camera was last seen. The screen coming back claims again
/// before then; Back brings the bar a moment after the night screen has gone.
nonisolated struct AppTabBarRelease: Equatable {
    /// Past a cover's closing, short enough that Back brings the bar straight away.
    static let grace: TimeInterval = 0.3

    /// The last time the claim was known to be needed.
    private(set) var lastNeeded: Date

    init(leftAt: Date) {
        lastNeeded = leftAt
    }

    mutating func isOver(cameraShowing: Bool, now: Date) -> Bool {
        if cameraShowing {
            lastNeeded = now
            return false
        }
        return now.timeIntervalSince(lastNeeded) >= Self.grace
    }
}

/// Whether a screen on screen has hidden the bar.
@MainActor
final class AppTabBarVisibility: ObservableObject {
    static let shared = AppTabBarVisibility()

    @Published private(set) var hiddenByScreen = false
    private var claims = AppTabBarClaims()
    /// Claims whose screens have left, each waiting to go (`leave`).
    private var releases: [String: Task<Void, Never>] = [:]

    private init() {}

    func hide(_ key: String) {
        cancelRelease(key)
        claims.hide(key)
        publish()
    }

    /// The screen is still there but no longer hides the bar.
    func show(_ key: String) {
        cancelRelease(key)
        claims.release(key)
        publish()
    }

    /// The screen has left the screen (`AppTabBarRelease`).
    func leave(_ key: String) {
        cancelRelease(key)
        guard claims.holds(key) else { return }
        let leftAt = Date()
        releases[key] = Task { @MainActor [weak self] in
            var release = AppTabBarRelease(leftAt: leftAt)
            while !release.isOver(cameraShowing: NightCameraPresence.isShowing, now: Date()) {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.releases[key] = nil
            self.claims.release(key)
            self.publish()
        }
    }

    private func cancelRelease(_ key: String) {
        releases[key]?.cancel()
        releases[key] = nil
    }

    private func publish() {
        let hidden = claims.hidesBar
        if hidden != hiddenByScreen { hiddenByScreen = hidden }
    }
}

/// Whether the keyboard is up, from UIKit's will-show and will-hide, so the bar is gone
/// before the keyboard starts to rise.
@MainActor
final class KeyboardPresence: ObservableObject {
    static let shared = KeyboardPresence()

    @Published private(set) var isUp = false
    private var watches: Set<AnyCancellable> = []

    private init() {
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
            .sink { [weak self] _ in self?.isUp = true }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            .sink { [weak self] _ in self?.isUp = false }
            .store(in: &watches)
    }
}

// MARK: - Pages that end above the bar

private nonisolated struct AppTabBarTopKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// Where the bar and the fade over it start, down the screen; nil while it is hidden.
    nonisolated var appTabBarTop: CGFloat? {
        get { self[AppTabBarTopKey.self] }
        set { self[AppTabBarTopKey.self] = newValue }
    }
}

extension View {
    /// Ends this page where the bar starts, so its last row scrolls clear of it. The bar is a
    /// safe area inset round the tabs (`AppTabBarHost`), but that doesn't reach the pages
    /// inside their navigation stacks: every page in one asks for the room itself.
    func endsAboveAppTabBar() -> some View {
        modifier(AboveAppTabBar())
    }
}

private struct AboveAppTabBar: ViewModifier {
    @Environment(\.appTabBarTop) private var barTop
    /// Where the page's safe area ends, down the screen.
    @State private var pageBottom: CGFloat?

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, AppTabBarLayout.missingRoom(pageBottom: pageBottom, barTop: barTop))
            // Outside the padding, so the room given never counts as room missing.
            .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { pageBottom = $0 }
    }
}

extension View {
    /// Hides the tab bar while this screen is on screen and `active`, as the full-screen
    /// story pages do. A night camera over the screen keeps the bar hidden
    /// (`AppTabBarRelease`).
    func hidesAppTabBar(active: Bool = true) -> some View {
        modifier(AppTabBarHider(active: active))
    }
}

private struct AppTabBarHider: ViewModifier {
    let active: Bool
    @State private var key = UUID().uuidString
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                onScreen = true
                claim(active: active, onScreen: true)
            }
            .onChange(of: active) { _, now in
                claim(active: now, onScreen: onScreen)
            }
            .onDisappear {
                onScreen = false
                AppTabBarVisibility.shared.leave(key)
            }
    }

    private func claim(active: Bool, onScreen: Bool) {
        guard onScreen else { return }
        if active {
            AppTabBarVisibility.shared.hide(key)
        } else {
            AppTabBarVisibility.shared.show(key)
        }
    }
}

// MARK: - The bar

/// The bar along the bottom of the tabs: Social · Nights · [centre] · Search · Settings, on a
/// floating capsule of glass. Drawn only from what it is given, so it can be drawn alone
/// (`TabBarScreenshotTests`); `AppTabBarHost` feeds it and acts on its taps.
struct AppTabBar: View {
    let selected: AppTab
    let nightRunning: Bool
    /// The stage my running night is at: the camera takes its colour. Nil with no night.
    let liveStage: IntoxicationStage?
    /// My avatar for Settings; a person glyph before a profile exists.
    let profile: FriendProfile?
    /// What came in since the activity bell was last opened (`ActivityStore.unseenCount`).
    let unseenActivity: Int
    let friendsOut: Bool
    /// The post-drink ring round the camera (`PhotoNudge`).
    let nudgesPhoto: Bool
    /// VoiceOver's hint on the centre: `AppTabBarCenter.cameraHint` on the camera,
    /// `AppTabBarCenterTap.createAccountHint` on the moon while signed out.
    let centerHint: String
    let onTap: (AppTab) -> Void
    let onCenter: () -> Void

    /// The centre's disc with no night running, in one place so it is a one-line change.
    static let startNightColor: Color = AppColors.accent

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The finger on the bar, while it is down.
    @State private var touch: AppTabBarTouch?
    /// The pill has lifted into the lens, under the finger.
    @State private var lensUp = false
    @State private var lensTimer: Task<Void, Never>?
    @State private var barWidth: CGFloat = 0
    /// False again however the touch ends, a cancelled one included.
    @GestureState private var touching = false

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.social)
            tabButton(.home)
            centerButton
            tabButton(.search)
            tabButton(.settings)
        }
        .padding(.horizontal, AppTabBarLayout.rowPadding)
        .frame(height: AppTabBarLayout.height)
        .background(alignment: .leading) { pill }
        .modifier(AppTabBarMaterial())
        .overlay(alignment: .leading) { lens }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .contentShape(Rectangle())
        // The bar's only touch (`AppTabBarTouch`).
        .gesture(slide)
        .onChange(of: touching) { _, down in
            if !down { dropLens() }
        }
        .onChange(of: lensSlot) { old, new in
            if old != nil, new != nil { Haptics.shared.play(.selection) }
        }
        .padding(.horizontal, AppTabBarLayout.sideInset)
    }

    /// The slot under the lens, while it is up.
    private var lensSlot: Int? {
        lensUp ? touch?.slot(open: openSlot, barWidth: barWidth) : nil
    }

    private var openSlot: Int {
        AppTabBarLayout.slot(of: selected)
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if touch?.startX == value.startLocation.x {
                    touch?.move(to: value.location.x)
                    if touch?.slid == true { raiseLens() }
                } else {
                    touchDown(value)
                }
            }
            .onEnded { value in letGo(value) }
    }

    /// On a tab the pill lifts into the lens and comes to the finger straight away. The centre
    /// is an action, not a tab to rest on: the lens waits for a hold or a slide.
    private func touchDown(_ value: DragGesture.Value) {
        var finger = AppTabBarTouch(x: value.startLocation.x, at: value.time)
        finger.move(to: value.location.x)
        touch = finger
        lensTimer?.cancel()
        guard isOverCenter(finger), !finger.slid else {
            raiseLens()
            return
        }
        lensTimer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(AppTabBarLayout.lensHold))
            if !Task.isCancelled { raiseLens() }
        }
    }

    private func raiseLens() {
        guard !lensUp else { return }
        lensTimer?.cancel()
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
            lensUp = true
        }
    }

    private func letGo(_ value: DragGesture.Value) {
        var finger = touch ?? AppTabBarTouch(x: value.startLocation.x, at: value.time)
        finger.move(to: value.location.x)
        if AppTabBarLayout.reaches(y: value.location.y) {
            let speed = finger.speed(measured: value.velocity.width, at: value.time)
            let slot = finger.slot(open: openSlot, speed: speed, barWidth: barWidth)
            switch AppTabBarPick.pick(slot: slot, selected: selected,
                                      isTap: finger.isTap(at: value.time)) {
            case .tab(let tab): onTap(tab)
            case .center: onCenter()
            case .nothing: break
            }
        }
        dropLens()
    }

    /// The lens glides to the open tab and settles back into the pill there. Also when the
    /// touch is cut off.
    private func dropLens() {
        lensTimer?.cancel()
        lensTimer = nil
        touch = nil
        guard lensUp else { return }
        if reduceMotion {
            lensUp = false
            return
        }
        lensTimer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(AppTabBarLayout.lensLanding))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { lensUp = false }
        }
    }

    /// Where the pill or the lens is along the bar: under the finger, or on the open tab.
    private var markX: CGFloat {
        if lensUp, let touch { return touch.x }
        return AppTabBarLayout.slotCenter(openSlot, barWidth: barWidth)
    }

    /// Close behind the finger, then a soft settle onto the tab.
    private var markAnimation: Animation? {
        if reduceMotion { return nil }
        return lensUp && touch != nil
            ? Animation.interactiveSpring(response: 0.18, dampingFraction: 0.86)
            : Animation.spring(response: 0.35, dampingFraction: 0.78)
    }

    /// Behind the open tab at rest; it lifts into the lens under a finger.
    @ViewBuilder
    private var pill: some View {
        if barWidth > 0 {
            let size = AppTabBarLayout.pillSize(barWidth: barWidth)
            Capsule()
                .fill(Color.white.opacity(0.12))
                .frame(width: size.width, height: size.height)
                .opacity(lensUp ? 0 : 1)
                .offset(x: markX - size.width / 2)
                .animation(markAnimation, value: markX)
        }
    }

    /// The glass drop that follows the finger.
    @ViewBuilder
    private var lens: some View {
        if barWidth > 0 {
            AppTabBarLensPlace(isUp: lensUp, fingerX: markX, barWidth: barWidth) {
                Color.clear.modifier(AppTabBarLens())
            }
            .animation(markAnimation, value: markX)
        }
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let isSelected = tab == selected
        let title = AppTabBarText.title(tab)
        let traits: AccessibilityTraits = isSelected ? [.isButton, .isSelected] : [.isButton]
        return VStack(spacing: 3) {
            tabIcon(tab, selected: isSelected)
                .frame(height: 28)
            if AppTabBarLayout.showsLabels(at: dynamicTypeSize) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .foregroundStyle(isSelected ? Color.white : AppColors.textSecondary)
        .scaleEffect(lensSlot == AppTabBarLayout.slot(of: tab) ? 1.18 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: lensSlot)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A button to VoiceOver and Voice Control; a finger goes through the bar's own touch.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppTabBarText.label(tab, unseenActivity: unseenActivity,
                                                friendsOut: friendsOut, nightRunning: nightRunning))
        .accessibilityAddTraits(traits)
        .accessibilityAction { onTap(tab) }
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: AppTabBarText.symbol(tab))
        }
    }

    @ViewBuilder
    private func tabIcon(_ tab: AppTab, selected isSelected: Bool) -> some View {
        if tab == .settings, let profile {
            // The size of the other tabs' icons, so it sits in the bar like them.
            AvatarView(profile: profile, size: 24)
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(isSelected ? 1 : 0.15),
                                          lineWidth: isSelected ? 2 : 1)
                }
                .opacity(isSelected ? 1 : 0.75)
        } else {
            Image(systemName: AppTabBarText.symbol(tab))
                .font(.system(size: 20, weight: .semibold))
                .overlay(alignment: .topTrailing) { indicator(tab) }
        }
    }

    /// Social: the activity bell's count, or a green dot while a friend is out and nothing is
    /// new. Nothing drawn on the other tabs; Nights' VoiceOver label still says a night is
    /// running (`AppTabBarText.label`).
    @ViewBuilder
    private func indicator(_ tab: AppTab) -> some View {
        if tab == .social, unseenActivity > 0 {
            ActivityBadge(count: unseenActivity)
                .offset(x: 12, y: -6)
        // Only Social's "friends out". A running night of mine shows in the centre (the
        // camera), the pill and Nights' live card: a second green dot on Nights read the same
        // as Social's and meant something else.
        } else if tab == .social && friendsOut {
            Circle()
                .fill(AppColors.success)
                .frame(width: 8, height: 8)
                .offset(x: 5, y: -2)
        }
    }

    private var centerButton: some View {
        let center = AppTabBarCenter.for(nightRunning: nightRunning)
        let inputLabels: [String] = center == .camera ? ["Take a photo", "Camera"] : ["Start a night"]
        // The moon says what it does: it sits in the row like a tab, its name on the tabs'
        // line. The camera needs no words: a disc in the middle of the bar.
        let named = center == .startNight && AppTabBarLayout.showsLabels(at: dynamicTypeSize)
        let size = named ? AppTabBarLayout.namedCenterSize : AppTabBarLayout.centerSize
        return VStack(spacing: 3) {
            Image(systemName: center.symbol)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(centerInk(center))
                .frame(width: size, height: size)
                .background(Circle().fill(centerFill(center)))
                // A new stage fades in; it does not move, so Reduce Motion keeps it.
                .animation(.easeInOut(duration: 0.6), value: liveStage?.name)
                // In the tabs' icon slot, growing upwards so the name stays level.
                .frame(height: named ? 28 : size, alignment: .bottom)
            if named {
                Text("Start night")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        // As `HubCardPressStyle`, under a finger that hasn't lifted the lens.
        .opacity(pressesCenter ? 0.8 : 1)
        .scaleEffect(pressesCenter && !reduceMotion ? 0.96 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: pressesCenter)
        .overlay {
            if center == .camera && nudgesPhoto {
                PhotoNudgeRing(pulses: !reduceMotion,
                               diameter: AppTabBarLayout.cameraRingSize,
                               pulseScale: AppTabBarLayout.cameraRingPulse)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: nudgesPhoto)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(center.label)
        .accessibilityHint(centerHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onCenter() }
        // Voice Control: "Tap Camera" as well as the full label.
        .accessibilityInputLabels(inputLabels)
        .accessibilityShowsLargeContentViewer {
            Label(center.label, systemImage: center.symbol)
        }
    }

    private var pressesCenter: Bool {
        guard !lensUp, let touch else { return false }
        return isOverCenter(touch)
    }

    private func isOverCenter(_ finger: AppTabBarTouch) -> Bool {
        AppTabBarLayout.slot(at: finger.x, barWidth: barWidth) == AppTabBarLayout.centerSlot
    }

    /// The camera in my night's stage colour (white where none is given); the moon amber.
    private func centerFill(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.color ?? Color.white) : Self.startNightColor
    }

    private func centerInk(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.onColor ?? Color.black) : Color.black
    }
}

/// Keeps the lens under the finger, along the bar from its leading edge. The place moves with
/// an offset, and the lens comes and goes inside it: the offset inside the transition scaled
/// with it, so the lens slid in from the bar's left end, and an alignment guide there did
/// nothing, so the lens never left Social (1.0.22).
struct AppTabBarLensPlace<Lens: View>: View {
    let isUp: Bool
    let fingerX: CGFloat
    let barWidth: CGFloat
    @ViewBuilder let lens: () -> Lens

    var body: some View {
        let size = AppTabBarLayout.lensSize(barWidth: barWidth)
        ZStack {
            if isUp {
                lens()
                    .frame(width: size.width, height: size.height)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(x: AppTabBarLayout.lensX(at: fingerX, barWidth: barWidth))
        .allowsHitTesting(false)
    }
}

/// The lens over the bar: clear Liquid Glass on iOS 26, a light wash before it.
struct AppTabBarLens: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear, in: Capsule())
        } else {
            content
                .background(Color.white.opacity(0.16), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        }
    }
}

/// The bar's capsule: Liquid Glass on iOS 26, the system bar material before it. The live
/// night pill and the activity bell wear it too.
struct AppTabBarMaterial: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: .capsule)
        } else {
            content
                .background(Material.bar, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 6)
        }
    }
}

// MARK: - Live night pill

/// What the live night pill says.
nonisolated enum LiveNightPillText {
    /// "0.03": the friendly BAC (`BACText`).
    static func bac(_ value: Double) -> String {
        BACText.friendly(value)
    }

    /// How long the night has run: "35m", "1h 29m". A start still ahead (the phone's clock
    /// moved back) reads "0m".
    static func elapsed(since start: Date, now: Date) -> String {
        FriendNightFormat.duration(now.timeIntervalSince(start))
    }

    /// The same for VoiceOver, which reads "1h 29m" letter by letter: "1 hour 29 minutes",
    /// "35 minutes", "2 hours".
    static func spokenElapsed(since start: Date, now: Date) -> String {
        let total = FriendNightFormat.wholeMinutes(now.timeIntervalSince(start))
        let hours = total / 60
        let minutes = total % 60
        let mins = minutes == 1 ? "1 minute" : "\(minutes) minutes"
        guard hours > 0 else { return mins }
        let hrs = hours == 1 ? "1 hour" : "\(hours) hours"
        return minutes == 0 ? hrs : "\(hrs) \(mins)"
    }

    /// VoiceOver's label: "Your night, BAC 0.03 percent, 1 hour 29 minutes", then the
    /// driving mode or incognito its icons show.
    static func label(bac: Double, since start: Date, now: Date,
                      drivingMode: Bool, incognito: Bool) -> String {
        var parts = ["Your night", "BAC \(Self.bac(bac)) percent", spokenElapsed(since: start, now: now)]
        if drivingMode { parts.append("driving mode") }
        if incognito { parts.append("incognito") }
        return parts.joined(separator: ", ")
    }
}

/// The running night at the top of Social, Search and Settings: a live dot, the BAC in its
/// stage colour, how long the night has run and a chevron, with a car on a driving night and
/// a closed eye on an incognito one. A tap opens the night on Nights. Nights' own root shows
/// the fuller card instead.
struct LiveNightPill: View {
    let night: NightEvent
    let bac: Double

    @Environment(Router.self) private var router

    var body: some View {
        // Each update lands a second past the minute, so the whole minutes counted from it
        // never come up one short by a rounding error.
        TimelineView(.periodic(from: night.startTime.addingTimeInterval(1), by: 60)) { context in
            Button {
                router.pendingEventRoute = .event(night.id)
            } label: {
                pill(now: context.date)
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel(LiveNightPillText.label(bac: bac, since: night.startTime, now: context.date,
                                                        drivingMode: night.drivingMode,
                                                        incognito: night.isIncognito))
            .accessibilityHint("Opens your night")
        }
    }

    private func pill(now: Date) -> some View {
        let stage = IntoxicationStage.stage(for: bac)
        return HStack(spacing: 8) {
            liveDot
            Text(verbatim: "\(LiveNightPillText.bac(bac))%")
                .font(.system(.subheadline, design: .rounded, weight: .bold).monospacedDigit())
                .foregroundStyle(stage.color)
            if night.drivingMode {
                flag("car.fill")
            }
            if night.isIncognito {
                flag("eye.slash.fill")
            }
            Text(LiveNightPillText.elapsed(since: night.startTime, now: now))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(AppColors.textSecondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .imageScale(.small)
                .foregroundStyle(AppColors.textSecondary)
        }
        // One line, a little smaller at the largest sizes rather than wrapping.
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(minHeight: 44)
        .modifier(AppTabBarMaterial())
        .contentShape(Capsule())
    }

    /// A still 7 pt green dot in a soft halo.
    private var liveDot: some View {
        Circle()
            .fill(AppColors.success)
            .frame(width: 7, height: 7)
            .background {
                Circle()
                    .fill(AppColors.success.opacity(0.18))
                    .frame(width: 15, height: 15)
            }
    }

    private func flag(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppColors.textSecondary)
    }
}

/// Where the pill sits: centred under the status bar or the navigation bar, clear of the
/// content under it.
struct LiveNightPillPlacement: ViewModifier {
    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
    }
}

/// The pill while a night runs; nothing, and no room taken, otherwise. With `bellAction`
/// (Social's root) the row is always there, the activity bell at its right and the pill, if
/// a night runs, centred clear of it.
struct LiveNightPillSlot: View {
    /// What tapping the bell does; nil leaves the pill alone, as on the other roots.
    let bellAction: (() -> Void)?

    @EnvironmentObject var appState: AppState

    /// The bell's circle from the edge of the screen, as the feed's margins.
    private static let bellEdge: CGFloat = 16
    /// The pill from each side of the bell's row: clear of the bell, and still centred.
    private static let pillInset: CGFloat = 68

    /// The bell's touch area from the edge: it reaches past the circle all round.
    private static var bellPadding: CGFloat {
        bellEdge - (ActivityBellButton.touchSize - ActivityBellButton.diameter) / 2
    }

    init(bellAction: (() -> Void)? = nil) {
        self.bellAction = bellAction
    }

    var body: some View {
        if let bellAction {
            // As tall as the bell's touch area (or the pill), with the pill's own room over
            // and under it.
            ZStack {
                if let night = appState.activeEvent {
                    LiveNightPill(night: night, bac: currentBAC(night))
                        .padding(.horizontal, Self.pillInset)
                }
            }
            .frame(maxWidth: .infinity, minHeight: ActivityBellButton.touchSize)
            .overlay(alignment: .trailing) {
                ActivityBellButton(action: bellAction)
                    .padding(.trailing, Self.bellPadding)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.top, 4)
            .padding(.bottom, 8)
        } else if let night = appState.activeEvent {
            LiveNightPill(night: night, bac: currentBAC(night))
                .modifier(LiveNightPillPlacement())
        }
    }

    private func currentBAC(_ night: NightEvent) -> Double {
        _ = appState.bacTick
        return appState.currentBAC(for: night.id)
    }
}

extension View {
    /// The live night pill along the top of a tab's root, above its content, while a night
    /// runs. With `bellAction` (Social's feed) the row stays without a night, for the activity
    /// bell at its right.
    func liveNightPill(bellAction: (() -> Void)? = nil) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            LiveNightPillSlot(bellAction: bellAction)
        }
    }
}
