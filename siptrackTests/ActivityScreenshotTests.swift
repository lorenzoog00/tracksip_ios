import Foundation
import SwiftUI
import Testing
@testable import siptrack

/// The bell's list, full and empty, and the bell and its count. Also how the store's rows
/// become the list's, without a picture.
@Suite(.serialized)
@MainActor
struct ActivityScreenshotTests {
    static let now = Date(timeIntervalSince1970: 1_766_000_000)
    static let ana = FriendsSamples.profile("anapaula", name: "Ana Paula", color: "#C7B8FF")
    static let ben = FriendsSamples.profile("benja", color: "#8FD3FF")
    static let cy = FriendsSamples.profile("cy")

    static let photo = ActivityPhoto(owner: "me", ownerName: "lalo", startedAt: 1_765_990_000_000, photoId: "p1",
                                     thumbURL: nil, preview: nil)

    /// Ana and Benja's reaction row, out of `count` people.
    static func reaction(at: Date, count: Int) -> ActivityRow {
        .item(ActivityItem(id: "r_1", kind: .reaction, at: at, opened: false, photo: photo,
                           reactors: [ActivityReactor(uid: ana.uid, username: ana.username, reaction: nil),
                                      ActivityReactor(uid: ben.uid, username: ben.username, reaction: nil)],
                           count: count))
    }

    /// Ana's night, still on.
    static let night = NightKey(owner: ana.uid, startedAt: 1_765_999_000_000)

    /// One of each: what the server keeps, a request to answer, and nights of mine.
    static let storeRows: [ActivityRow] = [
        .item(ActivityItem(id: "n_ana", kind: .night, at: now.addingTimeInterval(-120), opened: false,
                           from: ana.uid, fromName: ana.username, night: night)),
        reaction(at: now.addingTimeInterval(-300), count: 2),
        .item(ActivityItem(id: "c_1", kind: .comment, at: now.addingTimeInterval(-900), opened: false,
                           from: ana.uid, fromName: ana.username, photo: photo, commentId: "c1",
                           text: "Best night ever, see you at the next one!")),
        .request(PendingRequest(profile: cy, createdAt: now.addingTimeInterval(-7200)), accepted: false),
        .request(PendingRequest(profile: ben, createdAt: now.addingTimeInterval(-10_000)), accepted: true),
        .moment(NightMoment(kind: .hundredDays, eventId: "beach", at: now.addingTimeInterval(-20_000), photos: 14, drinks: 6)),
        .item(ActivityItem(id: "a_ben", kind: .accepted, at: now.addingTimeInterval(-86_400), opened: true,
                           from: ben.uid, fromName: ben.username)),
        .moment(NightMoment(kind: .ready(weekday: "Saturday"), eventId: "bar", at: now.addingTimeInterval(-90_000),
                            photos: 3, drinks: 4)),
        .item(ActivityItem(id: "n_ben", kind: .night, at: now.addingTimeInterval(-200_000), opened: true,
                           from: ben.uid, fromName: ben.username, night: NightKey(owner: ben.uid, startedAt: 1))),
        .item(ActivityItem(id: "k_cy", kind: .contact, at: now.addingTimeInterval(-300_000), opened: true,
                           from: cy.uid, fromName: cy.username)),
        // Its night expired: only who commented is left.
        .item(ActivityItem(id: "c_gone", kind: .comment, at: now.addingTimeInterval(-500_000), opened: true,
                           from: ben.uid, fromName: ben.username, photo: photo)),
    ]

    static var rows: [ActivityListContent.Row] {
        ActivityListContent.rows(storeRows, newIds: ["n_ana", "r_1", "c_1"], friends: [ana], liveNights: [night], now: now)
    }

    @Test func rendersTheListAndTheBell() async throws {
        // The list scrolls: its first screenful, in its navigation bar.
        try await ScreenshotRig.shoot([
            ("list", AnyView(ActivityListContent(rows: Self.rows))),
            ("empty", AnyView(ActivityListContent(rows: []))),
        ], into: "activity/after") { view, text, scene in
            try await ScreenshotRig.draw(
                NavigationStack { view.navigationTitle("Activity").navigationBarTitleDisplayMode(.inline) }
                    .frame(width: ScreenshotRig.width).background(DSColor.background)
                    .environment(\.dynamicTypeSize, text).preferredColorScheme(.dark),
                height: ScreenshotRig.phoneHeight, in: scene)
        }
        try await ScreenshotRig.shoot([
            ("badge", AnyView(HStack { ActivityBadge(count: 3); ActivityBadge(count: 120) }.padding(DSSpacing.m))),
        ], into: "activity/after")
    }

    @Test func theRowsSayWhoDidWhatAndWhen() {
        let rows = Self.rows
        #expect(rows.map(\.id) == ["n_ana", "r_1", "c_1", "q_uid-cy", "q_uid-benja", "m_2_beach", "a_ben", "m_0_bar", "n_ben", "k_cy", "c_gone"])
        #expect(rows.filter(\.isNew).map(\.id) == ["n_ana", "r_1", "c_1"])
        #expect(rows[1].faces.map(\.username) == ["anapaula", "benja"])
        // A friend's own colour comes from my friends list; anyone else has none.
        #expect(rows[1].faces[0].avatarColor == "#C7B8FF")
        #expect(rows[1].faces[1].avatarColor == "")
        #expect(rows[1].time == "5m")
        #expect(rows[2].spoken.hasSuffix(", 15 minutes ago"))
        #expect(rows[6].photo == nil)
        #expect(String(ActivityListContent.words(rows[2].parts).characters).hasPrefix("anapaula commented: "))
        // Only a night still on says so.
        #expect(rows.map(\.isLive) == [true] + Array(repeating: false, count: 10))
        #expect(rows[0].time == "Live now")
        // A night of mine has no face.
        #expect(rows[5].faces.isEmpty)
        // A request whose date wasn't read shows no time.
        let undated = ActivityRow.request(PendingRequest(profile: Self.cy, createdAt: .distantPast), accepted: false)
        #expect(ActivityListContent.rows([undated], newIds: [], friends: [], now: Self.now).first?.time == nil)
    }

    private static func moves(_ rows: [ActivityRow], newIds: Set<String> = [],
                              now: Date = ActivityScreenshotTests.now) -> [String] {
        ActivityListContent.moves(ActivityListContent.rows(rows, newIds: newIds, friends: [ana], now: now))
    }

    /// Opening the list turns rows "New", even one below a row already opened from its push,
    /// and every half minute their times change: neither moves the list.
    @Test func theListDoesNotMoveForASectionOrATime() {
        let later = Self.now.addingTimeInterval(60)
        let opened = ActivityListContent.rows(Self.storeRows, newIds: ["c_1"], friends: [Self.ana], now: later)
        #expect(opened.first?.id == "c_1")
        #expect(Set(opened.map(\.id)) == Set(Self.storeRows.map(\.id)))
        #expect(Self.moves(Self.storeRows, newIds: ["c_1"], now: later) == Self.moves(Self.storeRows))
    }

    @Test func theListMovesForARowItsPlaceItsWordsOrItsAnswer() {
        let first = Self.moves(Self.storeRows)

        // Declined: its row alone goes.
        var declined = Self.storeRows
        declined.remove(at: 3)
        var left = first
        left.remove(at: 3)
        #expect(Self.moves(declined) == left)

        var accepted = Self.storeRows
        accepted[3] = .request(PendingRequest(profile: Self.cy, createdAt: Self.now.addingTimeInterval(-7200)), accepted: true)
        #expect(Self.moves(accepted) != first)

        // A third person reacts: the same row, in its place, with longer words.
        var reacted = Self.storeRows
        reacted[1] = Self.reaction(at: Self.now.addingTimeInterval(-300), count: 3)
        #expect(Self.moves(reacted) != first)

        // The same words, now older than the comment: the row changes its place.
        var older = Self.storeRows
        older[1] = Self.reaction(at: Self.now.addingTimeInterval(-1000), count: 2)
        var swapped = first
        swapped.swapAt(1, 2)
        #expect(Self.moves(older) == swapped)
    }
}
