//
//  FriendsScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws every state of the Friends screen, a friend's profile and the add-friend sheet for a
/// look without a device, each at the default
/// text size and at a large accessibility one. Each state is built from the fake services
/// and a hand-made snapshot, so nothing here builds a `FriendsStore` or touches Firebase.
/// The PNGs land in `build/screenshots/friends/`, uploaded with the `screenshots` artifact.
/// Only a missing image or a state that is not the one named fails; how they look is for a
/// person, against the mockup.
@Suite(.serialized)
@MainActor
struct FriendsScreenshotTests {
    private static let width: CGFloat = 375
    /// Taller than any page; a page that reports more is drawn cut.
    private static let maxHeight: CGFloat = 6000

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    @Test func rendersEveryStateOfTheFriendsScreen() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = await Self.pages()
        #expect(pages.count == 7)
        for page in pages {
            for size in Self.sizes {
                let image = try await Self.render(page.view, text: size.text, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    /// A friend's profile, and the sheet a shared link opens. The feed's night card draws
    /// its curve in over about a second and a half, so these pages wait longer.
    @Test func rendersAProfileAndTheAddFriendSheet() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.profilePages()
        #expect(pages.count == 7)
        for page in pages {
            for size in Self.sizes {
                let image = try await Self.render(page.view, text: size.text, in: scene, settle: .seconds(2))
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - People

    private static let phone = "+525512345678"
    private static let diegoPhone = "+525500000001"

    private static let me = FriendsSamples.profile("lalo", name: "Lalo", color: "#C7B8FF")
    private static let ana = FriendsSamples.profile("anapaula", name: "Ana Paula", color: "#C7B8FF")
    private static let mariana = FriendsSamples.profile("marianag", name: "Mariana", color: "#8FD3FF")
    private static let diego = FriendsSamples.profile("diegor", name: "Diego Ruiz", color: "#FFD27A")
    private static let pablo = FriendsSamples.profile("pablo", name: "Pablo Mendoza", color: "#9BE5B0")
    private static let regina = FriendsSamples.profile("regina", color: "#FFB3C7")
    private static let outgoing = FriendsSamples.profile("emilio", name: "Emilio", color: "#FFD27A")

    private static let friends: [FriendProfile] = [
        ana,
        FriendsSamples.profile("bruno", name: "Bruno Castillo", color: "#8FD3FF"),
        FriendsSamples.profile("carla", color: "#9BE5B0"),
        FriendsSamples.profile("dani", name: "Daniela", color: "#FFD27A"),
        FriendsSamples.profile("fer", name: "Fernanda Ortiz de la Vega", color: "#FFB3C7"),
        FriendsSamples.profile("gus", name: "Gustavo", color: "#C7B8FF"),
    ]

    private static let entries: [ContactEntry] = [
        FriendsSamples.contact("c1", "Diego Ruiz", diegoPhone),
        FriendsSamples.contact("c2", "Santi", "+525500000002"),
        FriendsSamples.contact("c3", "Sofía Hernández", "+525500000003"),
        FriendsSamples.contact("c4", "Tomás", "+525500000004"),
    ]

    /// Everything: requests both ways, a contact found and contacts to invite, suggestions,
    /// and friends with one of them out tonight.
    private static var fullSnapshot: FriendsSnapshot {
        FriendsSnapshot(
            myUid: me.uid, me: me, friends: friends,
            incoming: [PendingRequest(profile: mariana, createdAt: Date(timeIntervalSince1970: 1_800_000_000))],
            outgoing: [outgoing], liveUids: [ana.uid]
        )
    }

    // MARK: - Pages

    /// The store behind one picture, on fakes.
    private static func makeStore(phone: String? = "+525512345678", access: ContactsAccess = .allowed,
                                  matched: [FriendProfile] = [], suggestions: [PersonSuggestion] = [],
                                  searchResults: [String: [FriendProfile]] = [:]) -> FindFriendsStore {
        let social = FakeSocialService()
        social.suggestions = suggestions
        social.searchResults = searchResults
        social.matchResult = ContactMatchResult(
            profiles: matched.map { FriendsSamples.saved($0) },
            onTrackSip: matched.isEmpty ? [] : [diegoPhone]
        )
        let contacts = FakeContactsService()
        contacts.access = access
        contacts.entries = entries
        return FindFriendsStore(
            social: social, contacts: contacts, auth: FakeAuthService(phoneNumber: phone),
            local: FakeFriendsLocalStore(),
            uid: { "uid-lalo" },
            pause: { _ in }
        )
    }

    /// Where I stand with each person, read from the snapshot as `FriendsStore` would say it.
    private static func rowState(in snapshot: FriendsSnapshot) -> (String) -> PendingFriendActions.RowState {
        { uid in
            if snapshot.friends.contains(where: { $0.uid == uid }) { return .friend }
            if snapshot.incoming.contains(where: { $0.profile.uid == uid }) { return .accept }
            if snapshot.outgoing.contains(where: { $0.uid == uid }) { return .pending }
            return .add
        }
    }

    private static func screen(_ snapshot: FriendsSnapshot, _ store: FindFriendsStore,
                               query: String = "") -> AnyView {
        AnyView(FriendsContent(
            snapshot: snapshot, find: store, query: .constant(query),
            handlers: .inert(rowState: rowState(in: snapshot)),
            onShowCode: {}, onShare: {}, onAddPhone: {}, onCheckContacts: {}, onSeeAll: { _ in }
        ))
    }

    private static func pages() async -> [(name: String, view: AnyView)] {
        var pages: [(name: String, view: AnyView)] = []

        let full = makeStore(matched: [diego], suggestions: [
            PersonSuggestion(profile: pablo, reason: .mutualFriends(count: 3, via: "anapaula")),
            PersonSuggestion(profile: regina, reason: .mutualFriends(count: 1, via: nil)),
        ])
        await full.appeared()
        #expect(full.contactResult != nil, "full: the contacts check did not finish")
        #expect(full.invitable().count == 3)
        #expect(full.suggestions.count == 2)
        pages.append(("full", screen(fullSnapshot, full)))

        let found = makeStore(searchResults: ["mar": [mariana, regina, ana, pablo]])
        found.queryChanged("mar")
        await found.waitUntilIdle()
        #expect(found.search == .results([mariana, regina, ana, pablo]))
        pages.append(("search-results", screen(fullSnapshot, found, query: "mar")))

        let nobody = makeStore()
        nobody.queryChanged("marianx")
        await nobody.waitUntilIdle()
        #expect(nobody.search == .empty(query: "marianx"))
        pages.append(("search-empty", screen(fullSnapshot, nobody, query: "marianx")))

        // A new account: no friends, and contacts never asked for, so the row has "Check".
        let alone = makeStore(access: .notDetermined)
        await alone.appeared()
        #expect(alone.contacts == .ready)
        pages.append(("no-friends", screen(FriendsSnapshot(myUid: me.uid, me: me), alone)))

        let friendsOnly = FriendsSnapshot(myUid: me.uid, me: me, friends: friends, liveUids: [ana.uid])

        let noPhone = makeStore(phone: nil)
        await noPhone.appeared()
        #expect(noPhone.contacts == .needsPhone)
        pages.append(("needs-phone", screen(friendsOnly, noPhone)))

        let denied = makeStore(access: .denied)
        await denied.appeared()
        #expect(denied.contacts == .denied)
        pages.append(("contacts-denied", screen(friendsOnly, denied)))

        let code = QRCode.image(for: YourCodeContent.link(for: me), side: YourCodeContent.codeSide)
        #expect(code != nil, "your-code: no QR code")
        pages.append(("your-code", AnyView(YourCodeContent(
            profile: me, code: code, copied: false, onClose: {}, onShare: {}, onCopy: {}
        ))))

        return pages
    }

    // MARK: - Profile pages

    private static let stats = ProfileStats(
        nights: 27, avgDrinks: 4.2, avgWater: 1.5, favoriteDrink: "Margarita",
        memberSince: Date(timeIntervalSince1970: 1_740_787_200)
    )

    /// One of Ana's nights, from minutes ago: a rise to the peak and a slow fall, sampled
    /// every 5 minutes, four drinks.
    private static func night(startedMinutesAgo: Double, endedMinutesAgo: Double?, peak: Double,
                              now: Date) -> FeedItem {
        let start = now.addingTimeInterval(-startedMinutesAgo * 60)
        let end = endedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        let last = end ?? now.addingTimeInterval(-10 * 60)
        let count = Int(((end ?? now).timeIntervalSince(start) / SharedNight.sampleInterval).rounded(.up)) + 2
        let samples = (0..<count).map { i -> Double in
            let t = Double(i) / Double(max(count - 1, 1))
            return max(0, peak * (t < 0.4 ? t / 0.4 : 1 - (t - 0.4) * 0.6))
        }
        let drinks = ["Beer", "Margarita", "Beer", "Tequila"].enumerated().map { index, name in
            SharedDrink(name: name, icon: name == "Beer" ? "beer-outline" : "wine-outline",
                        at: start.addingTimeInterval(Double(index + 1) * 15 * 60))
        }
        let shared = SharedNight(startedAt: start, endedAt: end, lastDrinkAt: last,
                                 expiresAt: (end ?? now).addingTimeInterval(SharedNight.lifetime),
                                 samples: samples, drinks: drinks)
        return FeedItem(profile: ana, night: shared)
    }

    private static func profile(_ person: FriendProfile, _ relation: FriendProfileRelation,
                                stats: FriendProfileState.StatsDisplay = .loading,
                                mutualLine: String? = nil, nights: [FeedItem] = [],
                                now: Date = Date()) -> AnyView {
        AnyView(FriendProfileContent(
            profile: person, relation: relation, stats: stats, mutualLine: mutualLine,
            nights: nights, now: now, isBusy: false,
            onAdd: {}, onAccept: {}, onCancel: {}, onOpenNight: { _ in }
        ))
    }

    private static func addFriend(_ lookup: AddFriendLookup, _ relation: AddFriendRelation? = nil,
                                  errorText: String? = nil) -> AnyView {
        AnyView(AddFriendContent(
            lookup: lookup, relation: relation, errorText: errorText, isBusy: false,
            onClose: {}, onRetry: {}, onAdd: {}, onAccept: {}, onReport: { _ in }, onBlock: { _ in }
        ))
    }

    private static func profilePages() -> [(name: String, view: AnyView)] {
        let now = Date()
        let live = night(startedMinutesAgo: 150, endedMinutesAgo: nil, peak: 0.07, now: now)
        let lastNight = night(startedMinutesAgo: 20 * 60, endedMinutesAgo: 15 * 60, peak: 0.09, now: now)
        // Past its 24 hours: the profile leaves it out.
        let expired = night(startedMinutesAgo: 40 * 60, endedMinutesAgo: 36 * 60, peak: 0.05, now: now)
        #expect(FeedOrdering.sections([live, lastNight, expired], now: now).live.count == 1)
        #expect(FeedOrdering.sections([live, lastNight, expired], now: now).recent.count == 1)

        return [
            // Out right now, with last night still in its 24 hours under it.
            ("profile-live", profile(ana, .friend, stats: .filled(stats), nights: [live, lastNight, expired],
                                     now: now)),
            ("profile-last-24h", profile(ana, .friend, stats: .filled(stats), nights: [lastNight], now: now)),
            // A friend with no stats and no night: both say so.
            ("profile-nothing", profile(regina, .friend, stats: .empty, nights: [expired], now: now)),
            ("profile-stranger", profile(pablo, .add,
                                         mutualLine: FriendProfileState.mutualLine(
                                             .mutualFriends(count: 3, via: "anapaula")))),
            ("profile-requested", profile(outgoing, .pending)),
            ("add-friend", addFriend(.found(diego), .stranger)),
            ("add-friend-failed", addFriend(.failed, errorText: "The Internet connection appears to be offline.")),
        ]
    }

    // MARK: - Drawing

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The page at its own height, on the app's background.
    /// - Parameter settle: How long the page runs before it is drawn, for its animations.
    private static func render(_ page: AnyView, text: DynamicTypeSize, in scene: UIWindowScene,
                               settle: Duration = .milliseconds(500)) async throws -> UIImage {
        let content = page
            .frame(width: width, alignment: .topLeading)
            .background(DSColor.background)
            .environment(\.dynamicTypeSize, text)
            .preferredColorScheme(.dark)
        let measuring = UIHostingController(rootView: content)
        measuring.safeAreaRegions = []
        let fitted = measuring.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        let height = fitted.isFinite && fitted >= 1 ? min(fitted.rounded(.up), maxHeight) : maxHeight
        // Pinned to the top, so a page taller than the picture loses its end, not its title.
        let hosting = UIHostingController(rootView: content.frame(maxHeight: .infinity, alignment: .top))
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        let window = FlatWindow(windowScene: scene)
        window.frame = bounds
        window.backgroundColor = .black
        window.overrideUserInterfaceStyle = .dark
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = hosting
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try await Task.sleep(for: settle)
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, 2)
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("FRIENDS-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
        #expect(!png.isEmpty)
    }

    private static func windowScene() async -> UIWindowScene? {
        for _ in 0..<50 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
                return active
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private static func outputDirectory() throws -> URL {
        #if targetEnvironment(simulator)
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("screenshots", isDirectory: true)
            .appendingPathComponent("friends", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("friends-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
