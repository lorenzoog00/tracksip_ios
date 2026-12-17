//
//  PostingScreenshotTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws posting as the owner sees it, for a look without a device: "Posted · Undo" from
/// the real toast window above the tab bar, at the default and the largest text size,
/// a post on its way in each of its states (posting, waiting, posted, couldn't post), the
/// preview after the shutter, and the camera's chrome.
/// The PNGs land in `build/screenshots/posting/`, which CI uploads with the
/// `screenshots` artifact. Only a missing image fails; how they look is for a person.
@Suite(.serialized)
@MainActor
struct PostingScreenshotTests {
    private struct Phone {
        let name: String
        let size: CGSize
        let safeArea: UIEdgeInsets
    }

    private static let small = Phone(name: "375", size: CGSize(width: 375, height: 667),
                                     safeArea: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))

    private final class PhoneWindow: UIWindow {
        var phoneSafeArea = UIEdgeInsets.zero
        override var safeAreaInsets: UIEdgeInsets { phoneSafeArea }
    }

    /// "Posted · Undo" over the tabs with the bar up: Undo whole, never "U…", and clear of
    /// the bar's raised centre. At this simulator's own screen size, so the toast window (the
    /// whole screen) lines up with the drawing under it.
    @Test func rendersPostedToastAboveTheTabBar() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let state = Self.appStateWithNight()
        // The bar draws the tab the Router says is on screen.
        let router = Router()
        router.selectedTab = .social
        let friends = FriendsStore(appState: state)
        // The bar's Social count reads it.
        let activity = ActivityStore(friends: friends)
        let appWindow = scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
        let screen = scene.screen.bounds.size
        let simulator = Phone(name: "\(Int(screen.width))", size: screen,
                              safeArea: appWindow?.safeAreaInsets ?? .zero)

        let sizes: [(name: String, category: UIContentSizeCategory, text: DynamicTypeSize)] = [
            ("default", .large, .large),
            ("ax5", .accessibilityExtraExtraExtraLarge, .accessibility5),
        ]
        for phone in [simulator] {
            for size in sizes {
                let content = ZStack {
                    AppColors.background.ignoresSafeArea()
                }
                .appTabBar(onReselect: { _ in }, onCreateAccount: {})
                .toastHost()
                .environment(\.dynamicTypeSize, size.text)
                .environmentObject(state)
                .environmentObject(friends)
                .environmentObject(activity)
                .environmentObject(FirebaseManager.shared)
                .environment(router)
                .preferredColorScheme(.dark)

                let image = try await Self.render(content, phone: phone, in: scene) { window in
                    // The toast window is the app's own, over the screen; its text size too.
                    let toasts = Self.toastWindows(in: scene)
                    toasts.forEach { $0.traitOverrides.preferredContentSizeCategory = size.category }
                    ToastCenter.shared.setWalled(false)
                    ToastCenter.shared.show(
                        Toast(icon: "checkmark", tone: .success, message: "Posted",
                              action: ToastAction("Undo") {}),
                        for: 30)
                    _ = window
                } overlays: {
                    Self.toastWindows(in: scene)
                }
                ToastCenter.shared.dismissAll()
                Self.toastWindows(in: scene).forEach {
                    $0.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
                }
                try Self.save(image, as: "posted-toast-over-tabbar-\(phone.name)-\(size.name).png", in: directory)
            }
        }
    }

    /// A post on its way in each state, from a real photo on this phone.
    @Test func rendersPendingPostStates() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let state = Self.appStateWithNight()
        let friends = FriendsStore(appState: state)
        let asset = try #require(NightPhotoStore.save(Self.samplePhoto(), eventId: "shot-night",
                                                      takenAt: Self.now.addingTimeInterval(-60)))
        defer { NightPhotoStore.delete(id: asset.id) }
        let me = FriendProfile(uid: "me", username: "you", photoURL: nil, avatarColor: "#F0A830")

        func queued(_ state: QueuedPost.State, attempts: Int) -> QueuedPost {
            QueuedPost(
                photoId: "AbCdEfGhIjKlMnOpQrSt", localAssetId: asset.id, eventId: "shot-night",
                startedAt: 1_800_000_000_000, takenAt: Self.now.addingTimeInterval(-60),
                drinkName: "Margarita", drinkIcon: "wine-outline", drinkNumber: 3, bac: 0.061,
                attempts: attempts, nextAttemptAt: Self.now, state: state
            )
        }
        let states: [(name: String, card: PendingPostCard)] = [
            ("posting", PendingPostCard(post: queued(.uploading, attempts: 1), profile: me, onDelete: {})),
            ("waiting", PendingPostCard(post: queued(.waiting, attempts: 1), profile: me, onDelete: {})),
            ("offline", PendingPostCard(post: queued(.waiting, attempts: 0), profile: me, offline: true,
                                        onDelete: {})),
            ("posted", PendingPostCard(post: queued(.uploading, attempts: 1), profile: me, posted: true,
                                       onDelete: {})),
            ("failed", PendingPostCard(post: queued(.failed, attempts: 5), profile: me, onDelete: {})),
        ]
        for text in [DynamicTypeSize.large, .accessibility3] {
            for entry in states {
                let content = ScrollView {
                    entry.card
                        .padding(.horizontal, 16)
                        .padding(.top, 24)
                }
                .background(AppColors.background)
                .environment(\.dynamicTypeSize, text)
                .environmentObject(state)
                .environmentObject(friends)
                .preferredColorScheme(.dark)
                let image = try await Self.render(content, phone: Self.small, in: scene)
                let size = text == .large ? "default" : "ax3"
                try Self.save(image, as: "pending-\(entry.name)-375-\(size).png", in: directory)
            }
        }
    }

    /// The preview after the shutter: ready to post, posting, posted, still posting, a
    /// turned-down post, and the Save variant for a photo that stays on the phone.
    @Test func rendersPostPreview() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let photo = Self.samplePhoto()
        let selfie = Self.samplePhoto()
        // Drink 4 · Out 2:04 · 0.05 BAC, at a fixed time so the picture doesn't change.
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let row = PostStampRow(PhotoStamp(drinkName: "Margarita", drinkIcon: "wine-outline",
                                          drinkNumber: 4, bac: 0.05),
                               takenAt: start.addingTimeInterval(124 * 60), nightStart: start)
        let states: [(name: String, phase: PostProgress.Phase, keeps: Bool)] = [
            ("ready", .ready, false),
            ("posting", .posting, false),
            ("posted", .posted, false),
            ("slow", .slow, false),
            ("rejected", .rejected("That photo can't be posted."), false),
            ("save", .ready, true),
        ]
        for text in [DynamicTypeSize.large, .accessibility3] {
            for state in states {
                let screen = PostPreviewContent(
                    main: photo,
                    inset: selfie,
                    row: state.keeps ? PostStampRow(drinkName: "Margarita", drinkIcon: "wine-outline",
                                                    drinkNumber: 4, takenAt: row.takenAt, out: row.out, bac: nil)
                                     : row,
                    phase: state.phase,
                    keepsOnPhone: state.keeps,
                    privateLine: state.keeps ? PhotoPosting.incognitoLine : nil,
                    onPost: {}, onDiscard: {}, onClose: {}
                )
                .environment(\.dynamicTypeSize, text)
                .preferredColorScheme(.dark)
                let image = try await Self.render(screen, phone: Self.small, in: scene)
                let size = text == .large ? "default" : "ax3"
                try Self.save(image, as: "preview-\(state.name)-375-\(size).png", in: directory)
            }
        }
    }

    /// The camera's chrome in direction A, around a still photo where the live camera goes:
    /// "Photo for your friends", flash · shutter · flip, and who sees it; then a night that
    /// keeps its photos on the phone.
    @Test func rendersCameraChrome() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        let photo = Self.samplePhoto()
        let states: [(name: String, privateLine: String?)] = [
            ("friends", nil),
            ("incognito", PhotoPosting.incognitoLine),
        ]
        for text in [DynamicTypeSize.large, .accessibility3] {
            for state in states {
                let screen = VStack(spacing: DSSpacing.s) {
                    CameraTopBar(title: CameraCopy.title(privateLine: state.privateLine),
                                 closeLabel: "Close camera", onClose: {})
                    GeometryReader { geometry in
                        let size = NightCameraView.previewSize(fitting: geometry.size)
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                    }
                    CameraFootnote(privateLine: state.privateLine)
                        .padding(.horizontal, DSSpacing.l)
                    CameraShutterRow(canShoot: true, flashOn: false, flashAvailable: true, canFlip: true,
                                     onFlash: {}, onShutter: {}, onFlip: {})
                        .padding(.bottom, DSSpacing.s)
                }
                .background(DSColor.background.ignoresSafeArea())
                .environment(\.dynamicTypeSize, text)
                .preferredColorScheme(.dark)
                let image = try await Self.render(screen, phone: Self.small, in: scene)
                let size = text == .large ? "default" : "ax3"
                try Self.save(image, as: "camera-\(state.name)-375-\(size).png", in: directory)
            }
        }
    }

    // MARK: - Scene

    private static let now = Date()

    private static func appStateWithNight() -> AppState {
        let state = AppState()
        state.entries = []
        state.waterEntries = []
        state.foodEntries = []
        let start = now.addingTimeInterval(-95 * 60)
        let event = NightEvent(
            id: "shot-night", userId: state.currentUserId, name: nil, startTime: start, endTime: nil,
            drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start
        )
        state.events = [event]
        state.bacTick = now
        return state
    }

    /// A busy picture, so the blur on a post that is going up shows.
    private static func samplePhoto() -> UIImage {
        let size = CGSize(width: 1080, height: 1440)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor.systemIndigo.cgColor, UIColor.systemOrange.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                         locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                     end: CGPoint(x: size.width, y: size.height), options: [])
            }
            for i in 0..<14 {
                let x = CGFloat((i * 173) % 1080)
                let y = CGFloat((i * 311) % 1440)
                UIColor.white.withAlphaComponent(0.55).setFill()
                UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 120, height: 120)).fill()
            }
            let text = "Friday Rooftop" as NSString
            text.draw(at: CGPoint(x: 80, y: 640), withAttributes: [
                .font: UIFont.systemFont(ofSize: 110, weight: .heavy),
                .foregroundColor: UIColor.white,
            ])
        }
    }

    private static func toastWindows(in scene: UIWindowScene) -> [UIWindow] {
        scene.windows.filter { String(describing: type(of: $0)).contains("ToastPassthroughWindow") }
    }

    // MARK: - Drawing

    private static func render<Content: View>(_ content: Content, phone: Phone, in scene: UIWindowScene,
                                              setUp: (UIWindow) -> Void = { _ in },
                                              overlays: () -> [UIWindow] = { [] }) async throws -> UIImage {
        let bounds = CGRect(origin: .zero, size: phone.size)
        let window = PhoneWindow(windowScene: scene)
        window.phoneSafeArea = phone.safeArea
        window.frame = bounds
        window.overrideUserInterfaceStyle = .dark
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        window.rootViewController = UIHostingController(rootView: content)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        // Layout, the toast window installing itself, and the photo's thumbnail.
        try await Task.sleep(for: .milliseconds(800))
        setUp(window)
        try await Task.sleep(for: .milliseconds(1200))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = scene.screen.scale
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let above = overlays().filter { !$0.isHidden }
        return renderer.image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
            // Windows the app draws over its own (the toast window), where they sit on screen.
            for overlay in above {
                _ = overlay.drawHierarchy(in: overlay.frame, afterScreenUpdates: true)
            }
        }
    }

    private static func save(_ image: UIImage, as name: String, in directory: URL) throws {
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("POSTING-SHOT \(name)")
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
            .appendingPathComponent("posting", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("posting-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
