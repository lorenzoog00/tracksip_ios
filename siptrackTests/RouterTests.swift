import Foundation
import Testing
import UserNotifications
@testable import siptrack

/// The Router's one door: what each link leaves for the screens to open, and what it asks of
/// the night. A tapped morning notification and an answered "Still out?" are read from the
/// app's own nights and plans, through the Router `AppContainer` connects to them.
@Suite(.serialized)
@MainActor
struct RouterTests {
    private static let user = "router-tests-user"
    private static let nightId = "router-tests-night"

    private func night(_ id: String, userId: String?, start: Date, end: Date?) -> NightEvent {
        NightEvent(
            id: id, userId: userId, name: nil, startTime: start, endTime: end,
            drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
        )
    }

    /// An account with only `nights` in it, whatever this simulator has stored, and the
    /// Router the app would connect to it.
    private func app(userId: String?, nights: [NightEvent],
                     drinksIn nightIds: [String] = []) -> (state: AppLifecycle, router: Router) {
        let state = AppLifecycle()
        state.session.currentUserId = userId
        state.nightStore.events = nights
        state.nightStore.entries = nightIds.map { id in
            DrinkEntry(id: "drink-\(id)", eventId: id, drinkTypeId: DrinkType.presets[0].id,
                       timestamp: Date().addingTimeInterval(-39 * 3600), quantity: 2, comment: nil,
                       volumeOverrideMl: nil, abvOverride: nil)
        }
        state.nightStore.waterEntries = []
        state.nightStore.foodEntries = []
        state.reports.morningPlans = [:]
        state.reports.nightRecoveries = []
        return (state, AppContainer.router(for: state))
    }

    /// A night that ended 36 hours ago: past its morning time, and inside the 48 hours its
    /// check-in stays open.
    private func lastNight(_ id: String) -> NightEvent {
        night(id, userId: Self.user, start: Date().addingTimeInterval(-40 * 3600),
              end: Date().addingTimeInterval(-36 * 3600))
    }

    private func plan(for id: String) -> MorningRecord {
        MorningRecord(id: id, symptoms: [.headache], severity: "heavy",
                      safety: PlanSafety(dontDrive: true, medicalHelp: false), plan: .sample,
                      createdAt: Date(timeIntervalSince1970: 1_795_161_600))
    }

    // MARK: - The morning notification

    @Test func aMorningNotificationForTheCheckInNightOpensItWithTheAnswerPicked() {
        let (state, router) = app(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])
        #expect(state.reports.morningCheckInEventId() == "friday")

        router.open(.morningCheckIn(eventId: "friday", preselected: .nausea))
        #expect(router.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: .nausea))

        // A plain tap picks no tile.
        router.pendingCheckIn = nil
        router.open(.morningCheckIn(eventId: "friday", preselected: nil))
        #expect(router.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: nil))
    }

    @Test func aMorningNotificationForANightWithItsPlanOpensThePlan() {
        let (state, router) = app(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])
        state.reports.morningPlans = ["friday": plan(for: "friday")]
        // The card is no longer for it, and the quick answer is not picked again.
        #expect(state.reports.morningCheckInEventId() == nil)

        router.open(.morningCheckIn(eventId: "friday", preselected: .nausea))
        #expect(router.pendingCheckIn == PendingCheckIn(eventId: "friday", preselected: nil))
    }

    @Test func aMorningNotificationForAnyOtherNightOpensNothing() {
        let (_, router) = app(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])

        router.open(.morningCheckIn(eventId: "thursday", preselected: .nausea))
        #expect(router.pendingCheckIn == nil)

        // Signed out there is no night to check in on.
        let (_, signedOut) = app(userId: nil, nights: [lastNight("friday")], drinksIn: ["friday"])
        signedOut.open(.morningCheckIn(eventId: "friday", preselected: .nausea))
        #expect(signedOut.pendingCheckIn == nil)
    }

    /// A sign-out wipes the account's data, and the check-in that showed it closes.
    @Test func wipingTheAccountClosesTheCheckIn() {
        let (state, router) = app(userId: Self.user, nights: [lastNight("friday")], drinksIn: ["friday"])
        router.open(.morningCheckIn(eventId: "friday", preselected: nil))
        #expect(router.pendingCheckIn != nil)

        state.onReset()
        #expect(router.pendingCheckIn == nil)
    }

    // MARK: - "Still out?"

    /// A night running for half an hour, on an account nobody is signed in to, so nothing
    /// is sent anywhere.
    private func appWithRunningNight() -> (state: AppLifecycle, router: Router) {
        let start = Date().addingTimeInterval(-30 * 60)
        return app(userId: nil, nights: [night(Self.nightId, userId: nil, start: start, end: nil)])
    }

    /// What answering leaves on this simulator: the answer's time and the next question.
    private func forgetAnswers() {
        UserDefaults.standard.removeObject(forKey: "siptrack.idle-night.answered.\(Self.nightId)")
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [IdleNight.notificationId])
    }

    @Test func tappingStillOutOpensTheRunningNight() {
        let (state, router) = appWithRunningNight()
        defer { forgetAnswers() }
        #expect(state.nightStore.activeEvent?.id == Self.nightId)

        router.open(.idleNight(eventId: Self.nightId, answer: .open))
        #expect(router.pendingEventRoute == .event(Self.nightId))
        // The tap counts as an answer: the quiet clock starts again.
        #expect(IdleNight.answered(eventId: Self.nightId) != nil)
        #expect(state.nightStore.activeEvent?.id == Self.nightId)
    }

    @Test func answeringStillOutKeepsTheNightAndOpensNothing() {
        let (state, router) = appWithRunningNight()
        defer { forgetAnswers() }

        router.open(.idleNight(eventId: Self.nightId, answer: .stillOut))
        #expect(router.pendingEventRoute == nil)
        #expect(IdleNight.answered(eventId: Self.nightId) != nil)
        #expect(state.nightStore.activeEvent?.id == Self.nightId)
    }

    @Test func anAnswerAboutANightThatIsNotRunningDoesNothing() {
        let (state, router) = appWithRunningNight()
        defer { forgetAnswers() }

        let answers: [IdleNight.Answer] = [.open, .stillOut, .end]
        for answer in answers {
            router.open(.idleNight(eventId: "another-night", answer: answer))
        }
        #expect(router.pendingEventRoute == nil)
        #expect(IdleNight.answered(eventId: "another-night") == nil)
        #expect(IdleNight.answered(eventId: Self.nightId) == nil)
        #expect(state.nightStore.activeEvent?.id == Self.nightId)
    }

    // MARK: - What each link leaves on the Router

    /// The night's commands a Router was asked for, in order.
    private final class Asked {
        var commands: [NightCommand] = []
    }

    /// A Router over an app whose running night is `running`.
    private func routerOver(running: String?, asked: Asked) -> Router {
        Router(context: { DeepLinkContext(activeEventId: running) },
               night: { asked.commands.append($0) })
    }

    /// What Crashlytics keeps as the tab on screen (`AppContainer` connects it).
    @Test func eachTabSwitchIsReported() {
        let router = Router()
        var tabs: [AppTab] = []
        router.onTabChange = { tabs.append($0) }
        router.selectedTab = .home
        router.showFriendsAtTop()
        #expect(tabs == [.home, .search])
    }

    @Test func aRouterStartsOnTheLaunchTabWithNothingToOpen() {
        let router = Router()
        #expect(router.selectedTab == .launch)
        #expect(router.cameraRequest == nil)
        #expect(router.pendingCheckIn == nil)
        #expect(router.pendingEventRoute == nil)
        #expect(router.pendingFriendLink == nil)
        #expect(router.pendingActivity == nil)
        #expect(!router.pendingOpenFriends)
        #expect(!router.pendingAppStore)
    }

    @Test func aFriendLinkLeavesTheNameForTheAddSheet() throws {
        let router = routerOver(running: nil, asked: Asked())
        let url = try #require(URL(string: "https://looqs.online/siptrack/u/ana"))
        let link = try #require(DeepLink(url: url))
        router.open(link)
        #expect(router.pendingFriendLink == "ana")
        // RootView switches the tab, once the session is known: not the link.
        #expect(router.selectedTab == .launch)
    }

    @Test func aPushLeavesWhatItsScreenOpens() {
        let router = routerOver(running: nil, asked: Asked())
        router.selectedTab = .home

        router.open(.friendRequest(username: "ana"))
        #expect(router.pendingActivity == .requests(username: "ana"))

        router.open(.friendAccepted(username: "ana", itemId: "item-1"))
        #expect(router.pendingActivity == .profile(username: "ana", itemId: "item-1"))

        router.open(.appStore)
        #expect(router.pendingAppStore)
        // None of these switches the tab itself: the screens that take them do.
        #expect(router.selectedTab == .home)

        router.open(.social)
        #expect(router.selectedTab == .social)
    }

    @Test func aFriendsPushSelectsSearchAndAsksForTheFriendsListOnce() {
        let router = routerOver(running: nil, asked: Asked())
        router.selectedTab = .home

        router.open(.friends)
        router.open(.friends)
        #expect(router.selectedTab == .search)
        #expect(router.pendingOpenFriends)

        // Friends takes the request: one list pushed, however many pushes were tapped.
        #expect(router.takeOpenFriends())
        #expect(!router.takeOpenFriends())
        #expect(!router.pendingOpenFriends)
    }

    @Test func theFeedsRequestsBannerAsksForFriendsAtItsTop() {
        let router = routerOver(running: nil, asked: Asked())
        router.selectedTab = .social
        let before = router.friendsToTop

        router.showFriendsAtTop()

        #expect(router.selectedTab == .search)
        #expect(router.friendsToTop != before)
        // The top of Friends, not the full list a push opens.
        #expect(!router.pendingOpenFriends)
    }

    @Test func theCameraLinkAsksForTheCameraWhateverIsRunning() {
        let router = routerOver(running: nil, asked: Asked())
        router.open(.camera(eventId: "night-1"))
        // RootView checks the night is still running.
        #expect(router.cameraRequest?.eventId == "night-1")
    }

    @Test func aLoggingLinkLogsOnlyIntoTheRunningNight() {
        let asked = Asked()
        let router = routerOver(running: "night-1", asked: asked)

        router.open(.logDrink(eventId: "night-1", drinkTypeId: "beer"))
        router.open(.logWater(eventId: "night-1"))
        #expect(asked.commands == [.logDrink(eventId: "night-1", drinkTypeId: "beer"),
                                   .logWater(eventId: "night-1")])

        // An old or guessed night: nothing is logged.
        router.open(.logDrink(eventId: "night-0", drinkTypeId: "beer"))
        router.open(.logWater(eventId: "night-0"))
        #expect(asked.commands.count == 2)

        // And nothing with no night running.
        let none = Asked()
        let idle = routerOver(running: nil, asked: none)
        idle.open(.logDrink(eventId: "night-1", drinkTypeId: "beer"))
        idle.open(.logWater(eventId: "night-1"))
        #expect(none.commands.isEmpty)
        // A logging link opens no screen.
        #expect(router.pendingEventRoute == nil)
        #expect(router.selectedTab == .launch)
    }

    @Test func endingFromStillOutEndsTheRunningNightAndOpensNothing() {
        let asked = Asked()
        let router = routerOver(running: "night-1", asked: asked)
        router.open(.idleNight(eventId: "night-1", answer: .end))
        #expect(asked.commands == [.end(eventId: "night-1")])
        #expect(router.pendingEventRoute == nil)
    }

    @Test func aPushedFriendLinkIsMarkedAsTheAccountsAndASharedOneIsNot() {
        let router = Router()
        router.open(push: .add(username: "ana"))
        #expect(router.pendingFriendLink == "ana")
        #expect(router.friendLinkFromPush)

        router.open(.addFriend(username: "bea"))
        #expect(router.pendingFriendLink == "bea")
        #expect(!router.friendLinkFromPush)
    }
}
