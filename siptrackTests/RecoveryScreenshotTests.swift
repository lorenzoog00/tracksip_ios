//
//  RecoveryScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the morning recovery plan and the check-in card on Home, each page at the default
/// text size and at a large accessibility one, from hand-made plans and nights. Nothing here
/// calls the network. The PNGs land in `build/screenshots/recovery/<folder>/`, uploaded with
/// the `screenshots` artifact. Only a missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct RecoveryScreenshotTests {
    private static let width: CGFloat = 375
    private static let folder = "after"

    private static let sizes: [(name: String, text: DynamicTypeSize, height: CGFloat)] = [
        ("default", .large, 1500),
        ("ax3", .accessibility3, 3600),
    ]

    @Test func rendersRecovery() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let pages = Self.pages()
        #expect(pages.count == 6)
        for page in pages {
            for size in Self.sizes {
                let screen = NavigationStack(path: .constant([0])) {
                    Color.clear
                        .navigationDestination(for: Int.self) { _ in page.view }
                }
                .frame(width: Self.width, height: size.height)
                .background(Color.black)
                .environment(\.dynamicTypeSize, size.text)
                .preferredColorScheme(.dark)
                let image = try await Self.render(AnyView(screen), height: size.height, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    // MARK: - Pages

    /// The plan's content, the first thing to do already ticked.
    private static func plan(_ record: MorningRecord) -> AnyView {
        let first = RecoveryPlanModel.make(record, ticked: []).sections.first?.items.first?.id
        return AnyView(ScrollView {
            RecoveryPlanContent(model: .make(record, ticked: Set([first].compactMap { $0 })))
        }
        .background(Color.black))
    }

    /// The state stays in the environment too: the store only reads it weakly.
    private static func card(aiReports: Bool) -> AnyView {
        let state = RecoverySamples.appState(aiReports: aiReports)
        return AnyView(ScrollView {
            MorningCheckInCard(eventId: RecoverySamples.night.id)
                .padding(16)
        }
        .background(Color.black)
        .appStores(state)
        .environment(state.reports)
        .environment(Router()))
    }

    private static func missingPlan() -> AnyView {
        let state = RecoverySamples.appState(aiReports: true)
        return AnyView(RecoveryPlanView(eventId: "none").appStores(state).environment(state.reports))
    }

    private static func pages() -> [(name: String, view: AnyView)] {
        [
            ("plan", plan(RecoverySamples.typical)),
            ("plan-recovery-mode", plan(RecoverySamples.recoveryMode)),
            ("plan-short", plan(RecoverySamples.short)),
            ("plan-missing", missingPlan()),
            ("checkin-card", card(aiReports: true)),
            ("checkin-card-ai-off", card(aiReports: false)),
        ]
    }

    // MARK: - Drawing

    private final class ShotWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The tallest slice drawn at once: a taller window draws nothing at 3x.
    private static let sliceHeight: CGFloat = 1600

    /// A screen of a fixed height, drawn a slice at a time and joined.
    private static func render(_ content: AnyView, height: CGFloat, in scene: UIWindowScene) async throws -> UIImage {
        var slices: [UIImage] = []
        var top: CGFloat = 0
        while top < height {
            let sliceHeight = min(Self.sliceHeight, height - top)
            let slice = content
                .frame(height: height, alignment: .top)
                .offset(y: -top)
                .frame(height: sliceHeight, alignment: .top)
                .clipped()
            slices.append(try await draw(AnyView(slice), height: sliceHeight, in: scene))
            top += sliceHeight
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = slices.first?.scale ?? 2
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            var y: CGFloat = 0
            for slice in slices {
                slice.draw(at: CGPoint(x: 0, y: y))
                y += slice.size.height
            }
        }
    }

    private static func draw(_ content: AnyView, height: CGFloat, in scene: UIWindowScene) async throws -> UIImage {
        let hosting = UIHostingController(rootView: content)
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .black
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        let window = ShotWindow(windowScene: scene)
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
        try await Task.sleep(for: .milliseconds(600))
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
        print("RECOVERY-SHOT \(folder)/\(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("recovery", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recovery-shots", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

// MARK: - Sample data

/// Hand-made plans and a night, shared by the pictures and the logic tests.
@MainActor
enum RecoverySamples {
    /// Friday 11 December 2026, 22:00 to 02:40.
    static var night: NightEvent {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 22))!
        return NightEvent(id: "friday", userId: nil, name: nil, startTime: start,
                          endTime: start.addingTimeInterval(4 * 3600 + 40 * 60), drivingMode: false,
                          bacLimit: nil, notes: nil, aiReport: nil, createdAt: start)
    }

    static func record(_ plan: MorningPlan, symptoms: [Symptom], severity: String,
                       safety: PlanSafety = PlanSafety(dontDrive: false, medicalHelp: false)) -> MorningRecord {
        MorningRecord(id: night.id, symptoms: symptoms, severity: severity, safety: safety, plan: plan,
                      createdAt: night.startTime.addingTimeInterval(12 * 3600))
    }

    /// The sample plan after a moderate night: two remedies, breakfast with a time and a
    /// fallback, two activities and a myth to skip.
    static var typical: MorningRecord {
        record(.sample, symptoms: [.headache, .wrecked], severity: "moderate")
    }

    /// A heavy night with nausea: the red recovery mode, "first food" and both safety lines.
    static var recoveryMode: MorningRecord {
        var plan = MorningPlan.sample
        plan.headline = "Rough one. Small sips of water, rest, and only eat when your stomach settles."
        plan.rightNow.append(PlanRemedy(icon: "bed.double.fill", title: "Lie on your side and rest for an hour",
                                        why: "Lying down settles the dizziness; your side is safest if you're sick."))
        return record(plan, symptoms: [.nausea, .headache, .dizzy], severity: "heavy",
                      safety: PlanSafety(dontDrive: true, medicalHelp: true))
    }

    /// A light morning: nothing to do right now, one activity, no fallback and no myth.
    static var short: MorningRecord {
        var plan = MorningPlan.sample
        plan.headline = "You're in good shape. Eat well and get some daylight."
        plan.rightNow = []
        plan.fallback = nil
        plan.activities = Array(plan.activities.prefix(1))
        plan.skip = nil
        plan.breakfast.when = nil
        return record(plan, symptoms: [.fine], severity: "light")
    }

    /// Five beers and two margaritas on Friday night, and no water.
    static func appState(aiReports: Bool) -> AppLifecycle {
        let state = TestApp().state
        let event = night
        state.nightStore.events = [event]
        state.nightStore.entries = ["beer", "beer", "beer", "beer", "beer", "margarita", "margarita"].enumerated().map {
            DrinkEntry(id: "e\($0.offset)", eventId: event.id, drinkTypeId: $0.element,
                       timestamp: event.startTime.addingTimeInterval(Double($0.offset) * 1800), quantity: 1,
                       comment: nil, volumeOverrideMl: nil, abvOverride: nil)
        }
        state.nightStore.waterEntries = []
        state.nightStore.foodEntries = []
        state.profileStore.userProfile.aiReportsEnabled = aiReports
        return state
    }
}
