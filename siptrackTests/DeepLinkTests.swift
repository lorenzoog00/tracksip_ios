import Foundation
import Testing
@testable import siptrack

/// The whole table of what a link does: every URL the app is opened with, every push the
/// server sends (the ones for older versions of the app included), the Lock Screen camera
/// button, the morning notification and the "Still out?" notification.
@MainActor
struct DeepLinkTests {
    // MARK: - URLs

    private func link(_ string: String) -> DeepLink? {
        URL(string: string).flatMap { DeepLink(url: $0) }
    }

    @Test func friendLinksOfEveryVersionOpenTheAddFriendSheet() {
        #expect(link("https://tracksip.online/u/lorenzo") == .addFriend(username: "lorenzo"))
        #expect(link("https://www.tracksip.online/u/lorenzo") == .addFriend(username: "lorenzo"))
        #expect(link("https://tracksip.online/u/LoRenzo/") == .addFriend(username: "lorenzo"))
        // What older builds shared, and what the web fallback page opens the app with.
        #expect(link("https://looqs.online/siptrack/u/lorenzo") == .addFriend(username: "lorenzo"))
        #expect(link("siptrack://u/lorenzo") == .addFriend(username: "lorenzo"))
        // A friend link wins over anything else in the URL.
        #expect(link("siptrack://u/lorenzo?event=n1") == .addFriend(username: "lorenzo"))
    }

    @Test func widgetAndLiveActivityLinksAreRead() {
        #expect(link("siptrack://drink?event=n1&type=beer") == .logDrink(eventId: "n1", drinkTypeId: "beer"))
        #expect(link("siptrack://water?event=n1") == .logWater(eventId: "n1"))
        #expect(link("siptrack://camera?event=n1") == .camera(eventId: "n1"))
        // An empty night is still read; the plan is what turns a log for it down.
        #expect(link("siptrack://water?event=") == .logWater(eventId: ""))
        #expect(link("siptrack://camera?event=") == .camera(eventId: ""))
    }

    @Test func anyOtherURLIsNotALink() {
        // A drink without its type, and anything without its night.
        #expect(link("siptrack://drink?event=n1") == nil)
        #expect(link("siptrack://drink?type=beer") == nil)
        #expect(link("siptrack://water") == nil)
        #expect(link("siptrack://camera") == nil)
        #expect(link("siptrack://camera?night=n1") == nil)
        // An unknown host, a friend link that names nobody valid, another scheme or site.
        #expect(link("siptrack://party?event=n1") == nil)
        #expect(link("siptrack://u/ab?event=n1") == nil)
        #expect(link("siptrack://u/lorenzo!") == nil)
        #expect(link("https://tracksip.online/drink?event=n1&type=beer") == nil)
        #expect(link("https://looqs.online/u/lorenzo") == nil)
        #expect(link("https://example.com/u/lorenzo") == nil)
        #expect(link("http://tracksip.online/u/lorenzo") == nil)
    }

    // MARK: - What each link does

    private let running = DeepLinkContext(activeEventId: "n1")
    private let noNight = DeepLinkContext()

    private func steps(_ link: DeepLink, in context: DeepLinkContext = DeepLinkContext()) -> [DeepLinkStep] {
        DeepLinkPlan.steps(for: link, in: context)
    }

    @Test func aFriendLinkAsksForTheAddFriendSheetWhateverTheState() {
        #expect(steps(.addFriend(username: "lorenzo")) == [.addFriend(username: "lorenzo")])
        #expect(steps(.addFriend(username: "lorenzo"), in: running) == [.addFriend(username: "lorenzo")])
    }

    @Test func aDrinkLinkLogsOnlyIntoTheRunningNight() {
        let drink = DeepLink.logDrink(eventId: "n1", drinkTypeId: "beer")
        #expect(steps(drink, in: running) == [.run(.logDrink(eventId: "n1", drinkTypeId: "beer"))])
        // No night running, another night running, or no night named: nothing.
        #expect(steps(drink, in: noNight).isEmpty)
        #expect(steps(drink, in: DeepLinkContext(activeEventId: "n2")).isEmpty)
        #expect(steps(.logDrink(eventId: "", drinkTypeId: "beer"), in: running).isEmpty)
        #expect(steps(.logDrink(eventId: "", drinkTypeId: "beer"), in: noNight).isEmpty)
    }

    @Test func aWaterLinkLogsOnlyIntoTheRunningNight() {
        #expect(steps(.logWater(eventId: "n1"), in: running) == [.run(.logWater(eventId: "n1"))])
        #expect(steps(.logWater(eventId: "n1"), in: noNight).isEmpty)
        #expect(steps(.logWater(eventId: "n1"), in: DeepLinkContext(activeEventId: "n2")).isEmpty)
        #expect(steps(.logWater(eventId: ""), in: noNight).isEmpty)
    }

    @Test func aLoggingLinkNeverOpensAScreen() {
        let logging: [DeepLink] = [.logDrink(eventId: "n1", drinkTypeId: "beer"), .logWater(eventId: "n1")]
        for link in logging {
            for step in steps(link, in: running) {
                guard case .run = step else {
                    Issue.record("\(link) asked for \(step)")
                    continue
                }
            }
        }
    }

    @Test func theCameraIsAskedForWhateverTheNight() {
        // The camera link and the Lock Screen button: RootView checks the night when it
        // serves the request, and says "This night has ended" when none runs.
        #expect(steps(.camera(eventId: "n1"), in: running) == [.camera(eventId: "n1")])
        #expect(steps(.camera(eventId: "n1"), in: noNight) == [.camera(eventId: "n1")])
        #expect(steps(.camera(eventId: "n1"), in: DeepLinkContext(activeEventId: "n2")) == [.camera(eventId: "n1")])
        #expect(steps(.camera(eventId: ""), in: running) == [.camera(eventId: "")])
    }

    @Test func aMorningNotificationOpensTheCheckInOnlyForItsNight() {
        let answered = DeepLink.morningCheckIn(eventId: "friday", preselected: .headache)
        let tapped = DeepLink.morningCheckIn(eventId: "friday", preselected: nil)
        // The night the Home card is for: the check-in, with the quick answer picked.
        let due = DeepLinkContext(checkInEventId: "friday")
        #expect(steps(answered, in: due) == [.checkIn(eventId: "friday", preselected: .headache)])
        #expect(steps(tapped, in: due) == [.checkIn(eventId: "friday", preselected: nil)])
        // Its plan already exists: the plan, with no tile to pick.
        let planned = DeepLinkContext(nightsWithMorningPlan: ["friday"])
        #expect(steps(answered, in: planned) == [.checkIn(eventId: "friday", preselected: nil)])
        #expect(steps(tapped, in: planned) == [.checkIn(eventId: "friday", preselected: nil)])
        // Any other night (a newer one started, or its time went by): just the app.
        #expect(steps(answered, in: DeepLinkContext()).isEmpty)
        #expect(steps(answered, in: DeepLinkContext(checkInEventId: "saturday")).isEmpty)
        #expect(steps(answered, in: DeepLinkContext(nightsWithMorningPlan: ["thursday"],
                                                    checkInEventId: "saturday")).isEmpty)
        // A night running makes no difference.
        #expect(steps(answered, in: DeepLinkContext(activeEventId: "n1", checkInEventId: "friday"))
            == [.checkIn(eventId: "friday", preselected: .headache)])
    }

    @Test func aTappedMorningNotificationOpensTheRecapFirst() {
        let tapped = DeepLink.morningRecap(eventId: "friday")
        #expect(steps(tapped, in: DeepLinkContext(checkInEventId: "friday"))
            == [.checkIn(eventId: "friday", preselected: nil, recap: true)])
        #expect(steps(tapped, in: DeepLinkContext(nightsWithMorningPlan: ["friday"]))
            == [.checkIn(eventId: "friday", preselected: nil, recap: true)])
        // A memory, or an old notification: the recap too. Only the sheet leaves its check-in out.
        #expect(steps(tapped, in: DeepLinkContext(checkInEventId: "saturday"))
            == [.checkIn(eventId: "friday", preselected: nil, recap: true)])
    }

    @Test func stillOutAnswersOnlyForTheRunningNight() {
        #expect(steps(.idleNight(eventId: "n1", answer: .end), in: running) == [.run(.end(eventId: "n1"))])
        #expect(steps(.idleNight(eventId: "n1", answer: .stillOut), in: running)
            == [.run(.stillOut(eventId: "n1"))])
        // A tap counts as "still out", then opens the night.
        #expect(steps(.idleNight(eventId: "n1", answer: .open), in: running)
            == [.run(.stillOut(eventId: "n1")), .night(eventId: "n1")])
        // The question about a night that is no longer the running one is stale.
        let answers: [IdleNight.Answer] = [.end, .stillOut, .open]
        for answer in answers {
            #expect(steps(.idleNight(eventId: "n1", answer: answer), in: noNight).isEmpty)
            #expect(steps(.idleNight(eventId: "n1", answer: answer), in: DeepLinkContext(activeEventId: "n2")).isEmpty)
        }
    }

    // MARK: - Pushes, as the server sends them

    /// What a tapped push does, from its payload.
    private func push(_ userInfo: [AnyHashable: Any], in context: DeepLinkContext = DeepLinkContext()) -> [DeepLinkStep] {
        DeepLinkPlan.steps(for: DeepLink(push: PushRoute(userInfo: userInfo)), in: context)
    }

    private func photo(commentId: String? = nil, itemId: String? = nil) -> DeepLinkStep {
        .activity(.photo(ActivityPhotoTarget(
            key: NightKey(owner: "A", startedAt: 1700000000000, photoId: "p1"),
            ownerName: "", commentId: commentId, itemId: itemId
        )))
    }

    @Test func friendPushesOfEveryVersion() {
        // Before `route` existed, every push was a friend request: My friends.
        #expect(push(["aps": [:]]) == [.friends])
        // To a phone without the bell the server sends no `kind`: My friends, as in 1.0.26.
        #expect(push(["route": "friends", "username": "ana_9"]) == [.friends])
        #expect(push(["route": "friends"]) == [.friends])
        // With the bell: the request in its list, the new friend's profile.
        #expect(push(["route": "friends", "kind": "request", "username": "Ana_9"])
            == [.activity(.requests(username: "ana_9"))])
        #expect(push(["route": "friends", "kind": "accepted", "username": "ana_9", "item": "a_B"])
            == [.activity(.friend(username: "ana_9", itemId: "a_B"))])
        #expect(push(["route": "friends", "kind": "accepted", "username": "ana_9"])
            == [.activity(.friend(username: "ana_9", itemId: nil))])
        // A friend's night: that night, once Social has it.
        #expect(push(["route": "night", "username": "ana_9", "owner": "A", "started_at": 1700000000000, "item": "n_A"])
            == [.activity(.friend(username: "ana_9", itemId: "n_A",
                                  night: NightKey(owner: "A", startedAt: 1700000000000)))])
        // A kind this version doesn't know, or no valid username: My friends.
        #expect(push(["route": "friends", "kind": "party", "username": "ana_9"]) == [.friends])
        #expect(push(["route": "friends", "kind": "request", "username": "no way!"]) == [.friends])
        #expect(push(["route": "friends", "kind": "accepted"]) == [.friends])
    }

    @Test func contactPushes() {
        // A contact joined: the add sheet a friend link opens. Without a valid username, or
        // for someone who has no profile yet, Social.
        #expect(push(["route": "add", "username": "Ana_9"]) == [.addFriend(username: "ana_9")])
        #expect(push(["route": "add", "username": "no spaces"]) == [.selectTab(.social)])
        #expect(push(["route": "add"]) == [.selectTab(.social)])
        #expect(push(["route": "social", "username": "ana_9"]) == [.selectTab(.social)])
        #expect(push(["route": "social"]) == [.selectTab(.social)])
    }

    @Test func updateAnnouncementsOpenTheAppStore() {
        #expect(push(["route": "update"]) == [.appStore])
    }

    @Test func photoPushesOpenThePhoto() {
        let base: [AnyHashable: Any] = ["route": "thread", "owner": "A", "started_at": 1700000000000, "photo_id": "p1"]
        // From a server that sends no row or comment yet.
        #expect(push(base) == [photo()])
        // A reaction: its row in the bell. A comment, reply or mention: the comment too.
        var reaction = base
        reaction["item"] = "r_A_1700000000000_p1"
        #expect(push(reaction) == [photo(itemId: "r_A_1700000000000_p1")])
        var comment = base
        comment["item"] = "c_c1"
        comment["comment_id"] = "c1"
        #expect(push(comment) == [photo(commentId: "c1", itemId: "c_c1")])
    }

    @Test func nightPushesWithoutAPhotoOpenSocial() {
        // "Started a night", and the reactions and comments older versions still put on a
        // night itself: no photo to open.
        #expect(push(["route": "thread", "owner": "A", "started_at": 1700000000000]) == [.selectTab(.social)])
        #expect(push(["route": "thread", "owner": "A", "started_at": 1700000000000, "item": "c_c1",
                      "comment_id": "c1"]) == [.selectTab(.social)])
        #expect(push(["route": "thread"]) == [.selectTab(.social)])
    }

    @Test func aRouteThisVersionDoesNotKnowOpensMyFriends() {
        #expect(push(["route": "party"]) == [.friends])
    }

    @Test func aPushDoesTheSameWhateverTheState() {
        let payloads: [[AnyHashable: Any]] = [
            ["aps": [:]],
            ["route": "friends", "kind": "request", "username": "ana_9"],
            ["route": "friends", "kind": "accepted", "username": "ana_9", "item": "a_B"],
            ["route": "add", "username": "ana_9"],
            ["route": "social"],
            ["route": "update"],
            ["route": "thread", "owner": "A", "started_at": 1700000000000, "photo_id": "p1"],
        ]
        let states = [
            DeepLinkContext(),
            DeepLinkContext(activeEventId: "n1"),
            DeepLinkContext(activeEventId: "n1", nightsWithMorningPlan: ["n0"], checkInEventId: "n0"),
        ]
        for payload in payloads {
            let expected = push(payload)
            #expect(!expected.isEmpty)
            for state in states {
                #expect(push(payload, in: state) == expected)
            }
        }
    }

    // MARK: - Waiting for Social

    @Test func aLinkForSocialWaitsForASessionBeingRestored() {
        // A cold launch from a link or a push: the stored account is known, sign-in not yet.
        #expect(PendingLinkGate.decide(signedIn: false, sessionStored: true, tabsShowing: false) == .wait)
        #expect(PendingLinkGate.decide(signedIn: false, sessionStored: true, tabsShowing: true) == .wait)
    }

    @Test func aLinkForSocialIsHeldWhileNobodyIsSignedInOnTheTabs() {
        // Signed out for real, tabs or no tabs ("Not now" on the welcome shows them): the
        // invite waits for the account they are about to make.
        #expect(PendingLinkGate.decide(signedIn: false, sessionStored: false, tabsShowing: false) == .hold)
        #expect(PendingLinkGate.decide(signedIn: false, sessionStored: false, tabsShowing: true) == .hold)
        // Signed in, but on onboarding, restoring the profile or behind the update wall.
        #expect(PendingLinkGate.decide(signedIn: true, sessionStored: true, tabsShowing: false) == .hold)
        #expect(PendingLinkGate.decide(signedIn: true, sessionStored: false, tabsShowing: false) == .hold)
    }

    @Test func aLinkForSocialSwitchesToSocialOnceSignedInOnTheTabs() {
        #expect(PendingLinkGate.decide(signedIn: true, sessionStored: true, tabsShowing: true) == .showSocial)
        #expect(PendingLinkGate.decide(signedIn: true, sessionStored: false, tabsShowing: true) == .showSocial)
    }

    // MARK: - A friend link kept through sign-up

    /// A holder over a suite of its own, emptied when `body` ends.
    private func withHolder(_ body: (HeldFriendLink, UserDefaults) throws -> Void) throws {
        let name = "DeepLinkTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(HeldFriendLink(defaults: defaults), defaults)
    }

    /// Nothing left on the phone under the holder's key.
    private func nothingStored(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: HeldFriendLink.key) == nil
    }

    private let opened = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aHeldLinkIsTakenOnce() throws {
        try withHolder { held, _ in
            #expect(held.take(now: opened) == nil)
            held.hold("ana_9", now: opened)
            #expect(held.take(now: opened.addingTimeInterval(3600)) == "ana_9")
            #expect(held.take(now: opened.addingTimeInterval(3600)) == nil)
        }
    }

    @Test func aHeldLinkOutlivesTheHolderThatKeptIt() throws {
        // A relaunch: another holder over the same defaults finds it.
        try withHolder { held, defaults in
            held.hold("ana_9", now: opened)
            #expect(HeldFriendLink(defaults: defaults).take(now: opened.addingTimeInterval(86400)) == "ana_9")
            #expect(held.take(now: opened.addingTimeInterval(86400)) == nil)
        }
    }

    @Test func aHeldLinkExpiresAfterAWeek() throws {
        try withHolder { held, defaults in
            held.hold("ana_9", now: opened)
            #expect(held.take(now: opened.addingTimeInterval(7 * 86400 + 1)) == nil)
            // And it is gone, not just hidden.
            #expect(nothingStored(in: defaults))
            #expect(held.take(now: opened) == nil)
            // Just under a week still counts.
            held.hold("ana_9", now: opened)
            #expect(held.take(now: opened.addingTimeInterval(7 * 86400 - 1)) == "ana_9")
        }
    }

    @Test func anInvalidUsernameIsNeverHeld() throws {
        try withHolder { held, defaults in
            for name in ["ab", "no spaces", "Ana_9", "lorenzo!", "", String(repeating: "a", count: 21)] {
                held.hold(name, now: opened)
                #expect(nothingStored(in: defaults))
            }
            #expect(held.take(now: opened) == nil)
            // Nor does it replace a valid one.
            held.hold("ana_9", now: opened)
            held.hold("no way!", now: opened)
            #expect(held.take(now: opened) == "ana_9")
        }
    }

    @Test func theSameLinkHeldTwiceIsTakenOnce() throws {
        try withHolder { held, _ in
            held.hold("ana_9", now: opened)
            held.hold("ana_9", now: opened.addingTimeInterval(60))
            #expect(held.take(now: opened.addingTimeInterval(120)) == "ana_9")
            #expect(held.take(now: opened.addingTimeInterval(120)) == nil)
            // Held again, it keeps the time it was first opened.
            held.hold("ana_9", now: opened)
            held.hold("ana_9", now: opened.addingTimeInterval(6 * 86400))
            #expect(held.take(now: opened.addingTimeInterval(7 * 86400 + 1)) == nil)
        }
    }

    @Test func aNewerLinkReplacesTheHeldOne() throws {
        try withHolder { held, _ in
            held.hold("ana_9", now: opened)
            held.hold("lorenzo", now: opened.addingTimeInterval(60))
            #expect(held.take(now: opened.addingTimeInterval(120)) == "lorenzo")
            #expect(held.take(now: opened.addingTimeInterval(120)) == nil)
        }
    }

    @Test func clearingEmptiesTheHolder() throws {
        try withHolder { held, defaults in
            held.hold("ana_9", now: opened)
            held.clear()
            #expect(nothingStored(in: defaults))
            #expect(held.take(now: opened) == nil)
        }
    }
}
