import Foundation
import PDFKit
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws what a night leaves the app as, from its Summary: the picture it is shared as and
/// the health report's PDF, with calories and without, into `export/` of the `screenshots`
/// artifact. Both have a fixed size whatever the person's text size, so each is drawn once.
@Suite(.serialized)
@MainActor
struct ExportScreenshotTests {
    @Test func drawsTheShareCard() throws {
        let directory = try ScreenshotRig.outputDirectory("export")
        for (name, calories) in [("share-card", Optional(910.0)), ("share-card-no-calories", nil)] {
            let image = try #require(Self.card(calories: calories).image(), "\(name): no image")
            #expect(image.size == NightShareCard.size)
            try ScreenshotRig.save(image, as: "\(name).png", in: directory)
        }
    }

    @Test func drawsTheReport() throws {
        let directory = try ScreenshotRig.outputDirectory("export")
        for (name, calories) in [("report", Optional(910.0)), ("report-no-calories", nil)] {
            let renderer = ImageRenderer(content: NightReportPDFPage(data: Self.report(calories: calories)))
            renderer.scale = 2
            let image = try #require(renderer.uiImage, "\(name): no image")
            try ScreenshotRig.save(image, as: "\(name).png", in: directory)
        }
    }

    /// The PDF is one page, with its words as text a reader can select and search.
    @Test func writesTheReportAsOnePageOfText() throws {
        let url = try #require(exportNightReportPDF(Self.report(calories: 910)))
        let document = try #require(PDFDocument(url: url))
        #expect(document.pageCount == 1)
        let text = document.page(at: 0)?.string ?? ""
        #expect(text.contains("Wedding"))
        #expect(text.contains("hydration"))
    }

    /// The chart's hours run from the start to the end of the night, a day at most, each with
    /// its own label.
    @Test func readsTheCurveOnTheHour() {
        let hours = ShareCardHours.make(timeline: Self.timeline, start: Self.start, end: Self.event.endTime)
        #expect(hours.count == 7)
        #expect(hours.first?.bac == 0)
        #expect(hours.allSatisfy { $0.bac >= 0 })
        #expect(Set(hours.map(\.label)).count == hours.count)

        let long = ShareCardHours.make(timeline: Self.timeline, start: Self.start,
                                       end: Self.start.addingTimeInterval(30 * 3600))
        #expect(long.count == ShareCardHours.most)
        #expect(ShareCardHours.make(timeline: [], start: Self.start, end: nil).isEmpty)
    }

    // MARK: - A night

    private static let start = Date(timeIntervalSince1970: 1_796_500_000)

    private static let event = NightEvent(
        id: "wedding", userId: nil, name: "Wedding", startTime: start,
        endTime: start.addingTimeInterval(5.5 * 3600), drivingMode: false,
        bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
    )

    /// Up to 0.094 three and a half hours in, then down.
    private static let timeline: [BACDataPoint] = stride(from: 0.0, through: 5.5, by: 0.25).map { hours in
        let bac = hours < 3.5 ? 0.094 * sin(.pi / 2 * hours / 3.5) : max(0, 0.094 - 0.015 * (hours - 3.5))
        return BACDataPoint(date: start.addingTimeInterval(hours * 3600), bac: bac)
    }

    private static func card(calories: Double?) -> NightShareCard {
        NightShareCard(event: event, meanBAC: 0.061, drinkCount: 7, standardDrinks: 8.4,
                       timeline: timeline, calories: calories, waterCount: 3)
    }

    private static func report(calories: Double?) -> NightReportData {
        var profile = UserProfile()
        profile.birthYear = 1996
        profile.weightKg = 78
        return NightReportData(
            event: event,
            report: """
            Seven drinks over five and a half hours, most of them in the first two. The level \
            rose quickly and peaked around 0.094% shortly after the last drink.

            The fast start meant the liver was clearing alcohol at its usual rate while more \
            kept arriving, so the level climbed past the legal driving limit.

            Three glasses of water helped, but spacing them through the night would have kept \
            hydration steadier. A slower first hour is the simplest change for next time.
            """,
            drinkCount: 7, peakBAC: 0.094, calories: calories, waterCount: 3,
            standardDrinks: 8.4, userProfile: profile
        )
    }
}
