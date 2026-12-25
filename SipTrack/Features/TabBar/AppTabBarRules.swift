import Foundation
import SwiftUI

/// The tabs of the bottom bar (`AppTabBar`).
nonisolated enum AppTab: Hashable {
    /// The Nights screen (the old Home); the case name stays `home`.
    case home, social, search, settings
}

extension AppTab {
    /// The screen the app opens on, and returns to after a sign-out.
    static let launch: AppTab = .social
}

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

/// A finger on the bar, from coming down to letting go, the same one if it goes out of reach
/// and comes back. The bar has this one touch for taps and slides alike, as a system tab bar
/// does: the tabs used to be buttons of their own under the slide, and after a quick slide to
/// the next tab the first tab's button could still take the release, so nothing changed.
nonisolated struct AppTabBarTouch: Equatable {
    let startX: CGFloat
    let startedAt: Date
    private(set) var x: CGFloat
    /// It has moved along the bar, so it is no tap.
    private(set) var slid = false
    /// Near enough to the bar to pick. Further above it than `AppTabBarLayout.reach` nothing
    /// is lifted, lit or pressed, and letting go picks nothing.
    private(set) var reaches = true
    /// When the lens last lifted for it: `liftTime` later it has come, and follows a slide.
    var liftedAt: Date?
    private(set) var followed = false
    /// The slot the lens last ticked onto under it: letting go there owes no second tick.
    private(set) var ticked: Int?

    init(x: CGFloat, at time: Date) {
        startX = x
        startedAt = time
        self.x = x
    }

    /// `location` is from the bar's top leading corner.
    mutating func move(to location: CGPoint, at time: Date) {
        x = location.x
        // Back in reach, the lens lifts for it again.
        if !reaches { liftedAt = nil }
        reaches = location.y > -AppTabBarLayout.reach
        if abs(x - startX) > AppTabBarLayout.slideDistance { slid = true }
        followed = reaches && slid && liftedAt.map { time.timeIntervalSince($0) >= AppTabBarLayout.liftTime } == true
    }

    /// Whether the lens going onto slot `new` ticks: under the finger, not on its way home.
    mutating func ticks(from old: Int?, to new: Int?) -> Bool {
        guard reaches, old != nil, let new else { return false }
        ticked = new
        return true
    }

    /// How long a lens let down at `time` waits before it settles: what is left of its lift.
    func settleDelay(at time: Date) -> TimeInterval {
        let lift = AppTabBarLayout.liftTime
        return min(lift, max(0, lift - time.timeIntervalSince(liftedAt ?? startedAt)))
    }

    /// It shows the centre button pressed: it came down on it, an action and no tab to rest
    /// a lens on, and has not slid off it.
    func pressesCenter(barWidth: CGFloat) -> Bool {
        let center = AppTabBarLayout.centerSlot
        return reaches && AppTabBarLayout.slot(at: startX, barWidth: barWidth) == center
            && (!slid || AppTabBarLayout.slot(at: x, barWidth: barWidth) == center)
    }

    /// Whether it lifts the mark into the lens: on a tab as it lands, a tap included, and
    /// anywhere once it slides. Under Reduce Motion only a slide does, where a tap would
    /// just flash it.
    func liftsLens(barWidth: CGFloat, reduceMotion: Bool) -> Bool {
        reaches && !pressesCenter(barWidth: barWidth) && (slid || !reduceMotion)
    }

    /// The slot letting go now picks, none out of reach, with the tab in slot `open` on screen
    /// and the finger moving at `speed` points a second along the bar. Until it slides that is
    /// where it came down, as on a button: a tap that slips over its tab's edge is still that tab.
    func slot(open: Int, speed: CGFloat = 0, barWidth: CGFloat) -> Int? {
        guard reaches else { return nil }
        guard slid else { return AppTabBarLayout.slot(at: startX, barWidth: barWidth) }
        return AppTabBarLayout.slot(from: startX, to: x, speed: speed, open: open, barWidth: barWidth)
    }

    /// The middle of the lens over it: the middle of the tab it came down on until it
    /// slides, so a tap lifts that tab and has nowhere to go when let go; then under the
    /// finger, no further than the middle of the first and last tabs, where the lens is as
    /// far from the bar's end as from its top.
    func lensX(barWidth: CGFloat) -> CGFloat {
        func middle(_ slot: Int) -> CGFloat { AppTabBarLayout.slotCenter(slot, barWidth: barWidth) }
        guard slid else { return middle(AppTabBarLayout.slot(at: startX, barWidth: barWidth)) }
        return min(max(x, middle(0)), middle(AppTabBarLayout.slots - 1))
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

    static func pick(slot: Int?, selected: AppTab, isTap: Bool) -> AppTabBarPick {
        guard let slot, AppTabBarLayout.tabs.indices.contains(slot) else { return .nothing }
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

    var symbol: String { self == .camera ? "camera" : "moon.fill" }

    /// Its name for VoiceOver and the Large Content Viewer; the disc has no label.
    var label: String { self == .camera ? String(localized: "Take a photo") : String(localized: "Start a night") }

    /// VoiceOver's hint on the camera: "Photos stay on your phone" on an incognito night or
    /// without a username, where nothing posts; empty when the photo posts.
    static func cameraHint(isIncognito: Bool, hasUsername: Bool) -> String {
        PhotoPosting.posts(isIncognito: isIncognito, hasUsername: hasUsername) ? "" : String(localized: "Photos stay on your phone")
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
    static let createAccountHint = String(localized: "Create an account first")
}

/// Nights' stack for the centre's Create Account: sign-up alone, unless sign-up or sign-in is
/// already the screen on it (signed out, they are the only screens Nights' root pushes).
/// `nil` leaves the stack as it is, so a second tap never pushes it twice.
enum AppTabBarAccountRoute {
    static func path(from current: NavigationPath) -> NavigationPath? {
        let signUp = NavigationPath(.auth(signUp: true))
        return current == signUp || current == NavigationPath(.auth(signUp: false)) ? nil : signUp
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

/// The tabs' names, icons and VoiceOver labels.
nonisolated enum AppTabBarText {
    static func title(_ tab: AppTab) -> String {
        switch tab {
        case .social: return String(localized: "Social")
        case .home: return String(localized: "Nights")
        case .search: return String(localized: "Search")
        case .settings: return String(localized: "Settings")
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
            if unseenActivity > 0 { return String(localized: "Social, \(unseenActivity) new") }
            if friendsOut { return String(localized: "Social, friends out now") }
            return String(localized: "Social")
        case .home:
            return nightRunning ? String(localized: "Nights, night running") : String(localized: "Nights")
        case .search, .settings:
            return title(tab)
        }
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
