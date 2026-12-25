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

    static let storeRows: [ActivityRow] = [
        .item(ActivityItem(id: "r_1", kind: .reaction, at: now.addingTimeInterval(-300), opened: false, photo: photo,
                           reactors: [ActivityReactor(uid: ana.uid, username: ana.username, reaction: nil),
                                      ActivityReactor(uid: ben.uid, username: ben.username, reaction: nil)],
                           count: 2)),
        .item(ActivityItem(id: "c_1", kind: .comment, at: now.addingTimeInterval(-900), opened: false,
                           from: ana.uid, fromName: ana.username, photo: photo, commentId: "c1",
                           text: "Best night ever, see you at the next one!")),
        .request(PendingRequest(profile: cy, createdAt: now.addingTimeInterval(-7200)), accepted: false),
        .request(PendingRequest(profile: ben, createdAt: .distantPast), accepted: true),
        .item(ActivityItem(id: "a_ben", kind: .accepted, at: now.addingTimeInterval(-86_400), opened: true,
                           from: ben.uid, fromName: ben.username)),
    ]

    static var rows: [ActivityListContent.Row] {
        ActivityListContent.rows(storeRows, newIds: ["r_1", "c_1"], friends: [ana], now: now)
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
        #expect(rows.map(\.id) == ["r_1", "c_1", "q_uid-cy", "q_uid-benja", "a_ben"])
        #expect(rows.map(\.isNew) == [true, true, false, false, false])
        #expect(rows[0].faces.map(\.username) == ["anapaula", "benja"])
        // A friend's own colour comes from my friends list; anyone else has none.
        #expect(rows[0].faces[0].avatarColor == "#C7B8FF")
        #expect(rows[0].faces[1].avatarColor == "")
        #expect(rows[0].time == "5m")
        #expect(rows[1].spoken.hasSuffix(", 15 minutes ago"))
        #expect(rows[3].time == nil)
        #expect(rows[4].photo == nil)
        #expect(String(ActivityListContent.words(rows[1].parts).characters).hasPrefix("anapaula commented: "))
    }

    /// Opening the list turns rows "New", and every half minute their times change: neither
    /// moves the list. A row that goes does, and so does one whose request is accepted.
    @Test func theListMovesForARowOrItsAnswerButNotForItsTimeOrSection() {
        let first = ActivityListContent.rows(Self.storeRows, newIds: [], friends: [Self.ana], now: Self.now)
        let later = ActivityListContent.rows(Self.storeRows, newIds: ["r_1", "c_1"], friends: [Self.ana],
                                             now: Self.now.addingTimeInterval(60))
        #expect(later != first)
        #expect(later.map(\.movesFor) == first.map(\.movesFor))

        var accepted = Self.storeRows
        accepted[2] = .request(PendingRequest(profile: Self.cy, createdAt: Self.now.addingTimeInterval(-7200)), accepted: true)
        let answered = ActivityListContent.rows(accepted, newIds: [], friends: [Self.ana], now: Self.now)
        #expect(answered.map(\.id) == first.map(\.id))
        #expect(answered.map(\.movesFor) != first.map(\.movesFor))
        #expect(first.dropLast().map(\.movesFor) != first.map(\.movesFor))
    }
}
