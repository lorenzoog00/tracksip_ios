import Foundation
import Observation

/// The check-in RootView presents: a night, the tile a notification's quick answer
/// pre-selects, and whether the night's recap comes first (a plain tap on the
/// notification). One sheet per night, so the night is the identity.
struct PendingCheckIn: Identifiable, Equatable {
    let eventId: String
    let preselected: Symptom?
    var opensOnRecap = false

    var id: String { eventId }
}

/// What the screen is showing beyond one view's own state: the tab, and what a link, a push,
/// a notification or another tab has asked to open. `open` is the one door for everything
/// that arrives from outside the screen (`DeepLink`).
///
/// Step 1 of two: this state came from the old app state as it was, and the views that answered it
/// there answer it here. Each tab's stack and every sheet still belongs to its view.
@Observable
final class Router {
    /// The tab on screen, switched by the bottom bar (`AppTabBar`).
    var selectedTab: AppTab = .launch {
        didSet { if selectedTab != oldValue { onTabChange?(selectedTab) } }
    }
    /// Told of each switch: `AppContainer` keeps the tab with every crash (`Monitoring`).
    @ObservationIgnored var onTabChange: ((AppTab) -> Void)?
    /// Bumped each time Social is tapped in the bar while it is already showing; the hub
    /// feed answers by popping what it pushed and going back to its top.
    var socialReselect = 0
    /// Bumped each time Nights is tapped in the bar while its root is already showing; the
    /// Nights screen answers by going back to its top.
    var nightsReselect = 0

    /// Set by the lock-screen camera button and the camera link; RootView consumes it at once.
    var cameraRequest: CameraRequest? = nil
    /// A morning notification was tapped (or the Home card, or the summary's
    /// "Check in"): RootView presents the check-in for this night, with this
    /// tile pre-selected (nil for a plain tap). Setting it back to nil closes it.
    var pendingCheckIn: PendingCheckIn? = nil
    /// A screen to open on Nights, from anywhere: a night just started, the live night pill,
    /// a tap on "Still out?". The Nights stack switches to its tab, pushes it and clears this.
    var pendingEventRoute: Route? = nil
    /// A friend push without a `kind` (`PushRoute.friends`) was tapped: the tab is Search,
    /// where Friends pushes the full list of friends and clears this (`takeOpenFriends`).
    var pendingOpenFriends = false
    /// Bumped by `showFriendsAtTop`; the tabs answer by putting Search back on Friends, at
    /// its top.
    var friendsToTop = 0
    /// A friend link (universal or siptrack://u/) was opened: RootView switches to Social,
    /// which presents the add-friend sheet and clears this when it is dismissed.
    var pendingFriendLink: String? = nil
    /// The pending friend link came from a tapped push ("a contact joined"), not a shared
    /// link: it belongs to the signed-in account, so it is not kept through a sign-out.
    private(set) var friendLinkFromPush = false
    /// An activity push was tapped (a reaction, comment, reply or mention on a photo, a
    /// friend request or an acceptance): RootView switches to Social, which opens the photo,
    /// the bell's list or the new friend's profile, and clears this.
    var pendingActivity: ActivityOpen? = nil
    /// An update announcement was tapped: `AppStoreTapHost` opens the App Store and clears this.
    var pendingAppStore = false

    /// What a link's outcome depends on, read when the link arrives.
    private let context: () -> DeepLinkContext
    /// Does what a link asks of the night's data.
    private let runNightCommand: (NightCommand) -> Void

    /// `AppContainer` connects both to the app's data; left out, links see an app with no
    /// night and no plan, and logging links do nothing.
    init(context: @escaping () -> DeepLinkContext = { DeepLinkContext() },
         night: @escaping (NightCommand) -> Void = { _ in }) {
        self.context = context
        self.runNightCommand = night
    }

    /// Everything that arrives from outside the screen comes through here: a URL, a tapped
    /// push, the Lock Screen camera button, the morning notification and the answer to
    /// "Still out?". `DeepLinkPlan` decides; this does it.
    func open(_ link: DeepLink) {
        for step in DeepLinkPlan.steps(for: link, in: context()) {
            take(step)
        }
    }

    /// A tapped push, through the same door, marking a friend link it carries as the account's.
    func open(push route: PushRoute) {
        open(DeepLink(push: route))
        if case .add = route { friendLinkFromPush = true }
    }

    /// True once for each time the friends list was asked for: the screen that pushes it
    /// calls this, so two taps on a push open one list.
    func takeOpenFriends() -> Bool {
        guard pendingOpenFriends else { return false }
        pendingOpenFriends = false
        return true
    }

    /// Friends at its top, where Requests is, from another tab: the feed's "N friend
    /// requests" banner.
    func showFriendsAtTop() {
        selectedTab = .search
        friendsToTop &+= 1
    }

    private func take(_ step: DeepLinkStep) {
        switch step {
        case .selectTab(let tab):
            selectedTab = tab
        case .addFriend(let username):
            friendLinkFromPush = false
            pendingFriendLink = username
        case .activity(let activity):
            pendingActivity = activity
        case .friends:
            selectedTab = .search
            pendingOpenFriends = true
        case .appStore:
            pendingAppStore = true
        case .camera(let eventId):
            cameraRequest = CameraRequest(eventId: eventId)
        case .checkIn(let eventId, let preselected, let recap):
            pendingCheckIn = PendingCheckIn(eventId: eventId, preselected: preselected, opensOnRecap: recap)
        case .night(let eventId):
            pendingEventRoute = .event(eventId)
        case .run(let command):
            runNightCommand(command)
        }
    }
}
