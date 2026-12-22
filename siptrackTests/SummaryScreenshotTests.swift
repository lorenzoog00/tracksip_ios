//
//  SummaryScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws a past night's Summary for a look without a device, each night at the default text
/// size and at a large accessibility one. Each night is a hand-made `SummarySnapshot`, so
/// nothing here builds app state. The PNGs land in `build/screenshots/summary/`, uploaded
/// with the `screenshots` artifact. Only a missing image fails; how they look is for a
/// person, against the mockup.
@Suite(.serialized)
@MainActor
struct SummaryScreenshotTests {
    @Test func rendersEveryKindOfNight() async throws {
        let pages = Self.pages()
        #expect(pages.count == 6)
        // Each page as tall as its content.
        try await ScreenshotRig.shoot(pages.map { (name: $0.name, view: AnyView($0.view.fixedSize(horizontal: false, vertical: true))) },
                                      into: "summary")
    }

    /// The top of the screen as a phone shows it: pushed in a navigation stack, under the
    /// real bar (the system's back, share), at an iPhone's size.
    @Test func rendersTheScreenUnderItsBar() async throws {
        let scene = try await ScreenshotRig.windowScene()
        let directory = try ScreenshotRig.outputDirectory("summary")
        for size in ScreenshotRig.sizes {
            let screen = NavigationStack(path: .constant([0])) {
                Color.clear
                    .navigationDestination(for: Int.self) { _ in
                        ScrollView {
                            SummaryContent(snapshot: Self.typical, notes: .constant(""), notesSaved: false,
                                           actions: .inert)
                        }
                        .background(DSColor.background)
                        .summaryToolbar(canExportReport: true, onShareCard: {}, onExportReport: {})
                    }
            }
            .frame(width: ScreenshotRig.width, height: ScreenshotRig.phoneHeight)
            .environment(\.dynamicTypeSize, size.text)
            .preferredColorScheme(.dark)
            let image = try await ScreenshotRig.draw(screen, height: ScreenshotRig.phoneHeight, in: scene)
            try ScreenshotRig.save(image, as: "bar-\(size.name).png", in: directory)
        }
    }

    // MARK: - Nights

    /// Sat 5 Dec, 9:10 PM, in the simulator's own time zone, so the times read as written.
    private static func time(_ hours: Double) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21, minute: 10))!
        return start.addingTimeInterval(hours * 3600)
    }

    /// Up to `peak` at `peakAt` hours in, then down.
    private static func curve(until end: Double, drinks: [Double], peak: Double = 0.094,
                              peakAt: Double = 3.5) -> NightCurve {
        let values = stride(from: 0.0, through: end, by: 1.0 / 6).map { hours -> (date: Date, value: Double) in
            let bac = hours < peakAt ? peak * sin(.pi / 2 * hours / peakAt) : max(0, peak - 0.015 * (hours - peakAt))
            return (date: time(hours), value: bac)
        }
        return NightCurve(values: values, drinks: drinks.map { time($0) }, start: time(0), end: time(end))
    }

    /// The moments in the words and times `NightReview.highlights` writes them.
    private static let moments: [SummarySnapshot.Moment] = [
        SummarySnapshot.Moment(id: "fast", icon: "bolt.fill", title: "Fastest stretch",
                               detail: "3 drinks in 40 min · 45% of the night's alcohol",
                               time: time(1.2), relatedTime: time(1.85)),
        SummarySnapshot.Moment(id: "peak", icon: "chart.line.uptrend.xyaxis", title: "Estimated peak",
                               detail: "\(BACFormat.percent(0.094)) at \(NightReview.time(time(3.5))) · 20 min after the last drink logged",
                               time: time(3.5), relatedTime: nil),
        SummarySnapshot.Moment(id: "water", icon: "drop.fill", title: "Longest gap without logged water",
                               detail: "1h 50m · \(NightReview.time(time(1.33))) to \(NightReview.time(time(3.17)))",
                               time: time(1.33), relatedTime: time(3.17)),
    ]

    private static func log(_ items: [(String, Double)]) -> [SummarySnapshot.LogRow] {
        items.enumerated().map { SummarySnapshot.LogRow(id: "\($0.offset)", label: $0.element.0, time: time($0.element.1)) }
    }

    private static func burns(_ calories: Double) -> [SummarySnapshot.Burn] {
        ActivityEquivalence.allCases.map {
            SummarySnapshot.Burn(name: $0.name, icon: $0.icon, duration: $0.duration(calories: calories))
        }
    }

    /// A plain picture in a colour, standing in for a photo of the night.
    private static func photo(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 120))
            UIColor.white.withAlphaComponent(0.25).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 20, y: 30, width: 50, height: 50))
        }
    }

    private static let typicalDrinks = [0, 0.5, 1.2, 1.5, 1.85, 2.9, 3.3]

    /// Seven drinks, three waters, six photos and clips, a morning plan, everything.
    private static var typical: SummarySnapshot {
        let previews = [
            StoryAsset(id: "p1", timestamp: time(0.4), isVideo: false),
            StoryAsset(id: "p2", timestamp: time(2.2), isVideo: false),
            StoryAsset(id: "p3", timestamp: time(5.1), isVideo: false),
        ]
        return SummarySnapshot(
            title: "Wedding",
            dateLine: SummaryFormat.dateLine(start: time(0), end: time(5.5)),
            peak: SummarySnapshot.Peak(value: BACFormat.percent(0.094),
                                       detail: SummaryFormat.peakDetail(bac: 0.094, at: time(3.5))),
            curve: curve(until: 5.5, drinks: typicalDrinks),
            stats: [
                NightStatCell(id: "drinks", value: "7", label: "Drinks"),
                NightStatCell(id: "duration", value: NightFormat.duration(5.5 * 3600), label: "Duration"),
                NightStatCell(id: "water", value: "3", label: "Water", tone: .water),
                NightStatCell(id: "calories", value: "910", label: "Calories"),
                NightStatCell(id: "standard", value: "8.4", label: "Standard drinks"),
                NightStatCell(id: "pace", value: NightFormat.duration(30 * 60), label: "Per drink"),
            ],
            story: SummarySnapshot.Story(
                photoCount: 6, created: true, previews: previews, hasSavedVideo: true,
                thumbnails: [
                    "p1": photo(UIColor(red: 0.55, green: 0.30, blue: 0.45, alpha: 1)),
                    "p2": photo(UIColor(red: 0.20, green: 0.35, blue: 0.55, alpha: 1)),
                    "p3": photo(UIColor(red: 0.60, green: 0.45, blue: 0.25, alpha: 1)),
                ]
            ),
            morning: .plan(headline: "Slow start: two glasses of water, then eggs on toast before noon.",
                           isRecovery: false),
            moments: moments,
            comparison: NightReview.Comparison(count: 5, pace: 1.5, usualPace: 1.1, water: 0.4, usualWater: 0.6),
            calories: 910,
            burns: burns(910),
            log: log([("Beer", 0), ("Water · 250 mL", 0.3), ("Beer", 0.5), ("Margarita", 1.2), ("Tequila ×2", 1.5),
                      ("Water · 250 mL", 1.9), ("Tacos", 2.4), ("Wine", 2.9), ("Wine", 3.3), ("Water · 500 mL", 4.8)]),
            canExportReport: false
        )
    }

    /// Drinks but no photos and no water, on the morning of its check-in.
    private static var noPhotosNoWater: SummarySnapshot {
        SummarySnapshot(
            title: "Friday drinks",
            dateLine: SummaryFormat.dateLine(start: time(0), end: time(3)),
            peak: SummarySnapshot.Peak(value: BACFormat.percent(0.061),
                                       detail: SummaryFormat.peakDetail(bac: 0.061, at: time(2))),
            curve: curve(until: 3, drinks: [0, 0.7, 1.4, 2], peak: 0.061, peakAt: 2),
            stats: [
                NightStatCell(id: "drinks", value: "4", label: "Drinks"),
                NightStatCell(id: "duration", value: NightFormat.duration(3 * 3600), label: "Duration"),
                NightStatCell(id: "water", value: "0", label: "Water", tone: .water),
                NightStatCell(id: "standard", value: "4.2", label: "Standard drinks"),
                NightStatCell(id: "pace", value: NightFormat.duration(40 * 60), label: "Per drink"),
            ],
            story: SummarySnapshot.Story(photoCount: 0, created: false, previews: [],
                                         hasSavedVideo: false),
            morning: .checkIn,
            moments: [moments[0]],
            comparison: nil,
            calories: nil,
            burns: [],
            log: log([("IPA", 0), ("IPA", 0.7), ("Mezcal", 1.4), ("IPA", 2)]),
            canExportReport: false
        )
    }

    /// No drinks at all: no peak and no curve.
    private static var sober: SummarySnapshot {
        SummarySnapshot(
            title: "Movie night",
            dateLine: SummaryFormat.dateLine(start: time(0), end: time(3 + 10.0 / 60)),
            peak: nil,
            curve: nil,
            stats: [
                NightStatCell(id: "drinks", value: "0", label: "Drinks"),
                NightStatCell(id: "duration", value: NightFormat.duration(190 * 60), label: "Duration"),
                NightStatCell(id: "water", value: "2", label: "Water", tone: .water),
            ],
            story: nil,
            morning: .hidden,
            moments: [],
            comparison: nil,
            calories: nil,
            burns: [],
            log: log([("Water · 250 mL", 0.5), ("Popcorn", 1), ("Water · 250 mL", 2)]),
            canExportReport: false
        )
    }

    /// A name that takes three lines, two photos not made into a story yet, an old report.
    private static var longName: SummarySnapshot {
        let base = typical
        return SummarySnapshot(
            title: "Lalo's 30th birthday at the rooftop bar downtown with everyone from work",
            dateLine: base.dateLine, peak: base.peak, curve: base.curve, stats: base.stats,
            story: SummarySnapshot.Story(
                photoCount: 2, created: false,
                previews: [StoryAsset(id: "l1", timestamp: time(1), isVideo: false),
                           StoryAsset(id: "l2", timestamp: time(4), isVideo: false)],
                hasSavedVideo: false
            ),
            morning: .oldReport, moments: base.moments, comparison: nil,
            calories: base.calories, burns: base.burns, log: base.log, canExportReport: true
        )
    }

    private static func pages() -> [(name: String, view: AnyView)] {
        [
            ("typical", AnyView(SummaryContent(snapshot: typical, notes: .constant("Left the car at home. Great band."),
                                               notesSaved: true, actions: .inert))),
            // The same night with the calories' activities opened from their row.
            ("typical-burns-open", AnyView(SummaryContent(snapshot: typical, notes: .constant(""),
                                                          notesSaved: false, actions: .inert, showsBurns: true))),
            ("no-photos-no-water", AnyView(SummaryContent(snapshot: noPhotosNoWater, notes: .constant(""),
                                                          notesSaved: false, actions: .inert))),
            ("sober", AnyView(SummaryContent(snapshot: sober, notes: .constant(""),
                                             notesSaved: false, actions: .inert))),
            ("long-name", AnyView(SummaryContent(snapshot: longName, notes: .constant(""),
                                                 notesSaved: false, actions: .inert))),
            // What the "Night analysis" row opens on a night from before the morning plan.
            ("old-report", AnyView(CoachReportBody(
                item: OldNightReport.item(night: OldReportSamples.night(report: OldReportSamples.nightReport),
                                          brief: OldReportSamples.brief(OldReportSamples.recoveryBrief),
                                          showsCalories: true),
                actions: .inert)
                .padding(.horizontal, DSSpacing.m))),
        ]
    }
}

/// How the Summary writes its numbers, and how high its curve reaches.
@MainActor
struct SummaryFormatTests {
    @Test func writesLengthsInHoursAndMinutes() {
        #expect(NightFormat.duration(5.5 * 3600) == "5h 30m")
        #expect(NightFormat.duration(2 * 3600) == "2h")
        #expect(NightFormat.duration(45 * 60) == "45m")
        #expect(NightFormat.duration(10) == "1m")
    }

    @Test func writesTheLevelWithThreeDecimals() {
        #expect(BACFormat.percent(0.0941) == "0.094%")
        #expect(SummaryFormat.peakDetail(bac: 0.17, at: Date()).hasPrefix("Drunk · at "))
    }

    @Test func namesTheStoryByWhatIsInIt() {
        func story(_ photos: Int, created: Bool = true) -> SummarySnapshot.Story {
            SummarySnapshot.Story(photoCount: photos, created: created, previews: [], hasSavedVideo: false)
        }
        #expect(SummaryContent.storyTitle(story(0)) == "Story")
        #expect(SummaryContent.storyTitle(story(1)) == "Story · 1 photo")
        #expect(SummaryContent.storyTitle(story(6)) == "Story · 6 photos")
        #expect(SummaryContent.storySubtitle(story(0)) == "Replay the night with your photos.")
        #expect(SummaryContent.storySubtitle(story(2, created: false)) == "Ready to make")
        #expect(SummaryContent.storySubtitle(story(2)) == nil)
    }

    @Test func leavesRoomAboveTheCurvesPeak() {
        #expect(DSSparklineScale.top(for: []) == 1)
        #expect(DSSparklineScale.top(for: [0, 0]) == 1)
        #expect(abs(DSSparklineScale.top(for: [0.05, 0.1]) - 0.11) < 0.000_1)
    }
}
