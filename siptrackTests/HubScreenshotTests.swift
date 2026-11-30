import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the social hub's new pieces (the night card in each state, the photo
/// invitation, the Live now row, photo posts and pending posts) at the smallest and
/// largest iPhone widths, at the default and an accessibility text size, so their
/// layout can be looked at without a device. The PNGs land in
/// `build/paywall-shots/hub/`, which CI already uploads as the `paywall-shots`
/// artifact. Only a missing image fails the test; how a screen looks is for a person
/// to judge.
@Suite(.serialized)
@MainActor
struct HubScreenshotTests {
    private struct Phone {
        let name: String
        let size: CGSize
        let safeArea: UIEdgeInsets
        /// Tall enough to show the whole scene; no scrolling, no safe area.
        var isFull = false

        static let small = Phone(name: "375", size: CGSize(width: 375, height: 667),
                                 safeArea: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
        static let large = Phone(name: "440", size: CGSize(width: 440, height: 956),
                                 safeArea: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
        static func full(_ width: CGFloat, _ height: CGFloat) -> Phone {
            Phone(name: "\(Int(width))-full", size: CGSize(width: width, height: height),
                  safeArea: .zero, isFull: true)
        }
    }

    private struct Variant {
        let phone: Phone
        let text: DynamicTypeSize
        var label: String {
            let size: String
            switch text {
            case .large: size = "default"
            case .xxxLarge: size = "xxxl"
            case .accessibility3: size = "ax3"
            case .accessibility5: size = "ax5"
            default: size = "\(text)"
            }
            return "\(phone.name)-\(size)"
        }
    }

    private static let variants = [
        Variant(phone: .small, text: .large),
        Variant(phone: .large, text: .large),
        Variant(phone: .small, text: .accessibility3),
        Variant(phone: .full(375, 2600), text: .large),
        Variant(phone: .full(375, 5200), text: .accessibility3),
    ]

    private enum Scene: String, CaseIterable {
        case noNight = "hub-no-night"
        case live = "hub-live"
        case driving = "hub-driving-over-limit"
        case incognito = "hub-incognito"
        case invitation = "invitation"
        /// Scrolled past the night card: friends' posts with the floating capture bar.
        case captureBar = "hub-scrolled-capture-bar"
    }

    private final class PhoneWindow: UIWindow {
        var phoneSafeArea = UIEdgeInsets.zero
        override var safeAreaInsets: UIEdgeInsets { phoneSafeArea }
    }

    @Test func rendersHubScenes() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = Self.outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let photos = try Self.writeSamplePhotos()

        for hubScene in Scene.allCases {
            for variant in Self.variants {
                let state = Self.appState(for: hubScene)
                let friends = FriendsStore(appState: state)
                let content = Self.content(for: hubScene, state: state, photos: photos, full: variant.phone.isFull)
                    .environmentObject(state)
                    .environmentObject(friends)
                    .environmentObject(HubInvitationStore())
                    .environment(\.dynamicTypeSize, variant.text)
                    .preferredColorScheme(.dark)
                let image = try await Self.render(content, phone: variant.phone, in: scene)
                let png = try #require(image.pngData(), "\(hubScene.rawValue): no PNG")
                let name = "\(hubScene.rawValue)-\(variant.label).png"
                try png.write(to: directory.appendingPathComponent(name), options: .atomic)
                print("HUB-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
                #expect(!png.isEmpty)
            }
        }
    }

    /// The night screen with the "Posted · Undo" toast up, as right after a shot: the
    /// toast must sit clear of the Water / Food / End Night bar.
    @Test func rendersNightScreenWithPostedToast() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = Self.outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let variants = [Variant(phone: .small, text: .large), Variant(phone: .large, text: .large),
                        Variant(phone: .small, text: .accessibility3)]
        for variant in variants {
            let state = Self.appState(for: .live)
            state.selectedTab = .home
            let friends = FriendsStore(appState: state)
            let content = NavigationStack { ActiveEventView(eventId: "shot-night") }
                .toastHost()
                .environmentObject(state)
                .environmentObject(friends)
                .environmentObject(HubInvitationStore())
                .environment(\.dynamicTypeSize, variant.text)
                .preferredColorScheme(.dark)
            ToastCenter.shared.show(
                Toast(icon: "checkmark.circle.fill", message: "Posted", action: ToastAction("Undo") {}),
                for: 30)
            let image = try await Self.render(content, phone: variant.phone, in: scene)
            ToastCenter.shared.dismissAll()
            let name = "night-screen-posted-toast-\(variant.label).png"
            let png = try #require(image.pngData(), "\(name): no PNG")
            try png.write(to: directory.appendingPathComponent(name), options: .atomic)
            print("HUB-SHOT \(name)")
            #expect(!png.isEmpty)
        }
    }

    /// The night screen at this simulator's own size, with the toast window drawn over it as
    /// on screen: "Posted · Undo" must sit above Water / Food / End Night, never on them.
    @Test func rendersPostedToastOverTheNightScreen() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = Self.outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let appWindow = scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
        let size = scene.screen.bounds.size
        let phone = Phone(name: "\(Int(size.width))", size: size, safeArea: appWindow?.safeAreaInsets ?? .zero)

        let state = Self.appState(for: .live)
        // The night screen raises toasts only while Nights is the tab on screen.
        state.selectedTab = .home
        let friends = FriendsStore(appState: state)
        let content = NavigationStack { ActiveEventView(eventId: "shot-night") }
            .toastHost()
            .environmentObject(state)
            .environmentObject(friends)
            .environmentObject(HubInvitationStore())
            .preferredColorScheme(.dark)
        ToastCenter.shared.show(
            Toast(icon: "checkmark.circle.fill", message: "Posted", action: ToastAction("Undo") {}),
            for: 30)
        let image = try await Self.render(content, phone: phone, in: scene, overlays: {
            scene.windows.filter { String(describing: type(of: $0)).contains("ToastPassthroughWindow") }
        })
        ToastCenter.shared.dismissAll()
        let name = "night-screen-toast-window-\(phone.name).png"
        let png = try #require(image.pngData(), "\(name): no PNG")
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        print("HUB-SHOT \(name)")
        #expect(!png.isEmpty)
    }

    /// The night camera as the simulator shows it: no camera access asked yet, so the
    /// screen that explains where photos go, then its button.
    @Test func rendersNightCamera() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = Self.outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let variants = [Variant(phone: .small, text: .large), Variant(phone: .large, text: .large),
                        Variant(phone: .small, text: .accessibility5)]
        for variant in variants {
            let state = Self.appState(for: .live)
            let event = try #require(state.events.first)
            let content = NightCameraView(event: event, onCaptured: { _, _ in }, onClose: {})
                .environmentObject(state)
                .environment(\.dynamicTypeSize, variant.text)
                .preferredColorScheme(.dark)
            let image = try await Self.render(content, phone: variant.phone, in: scene)
            let name = "night-camera-\(variant.label).png"
            let png = try #require(image.pngData(), "\(name): no PNG")
            try png.write(to: directory.appendingPathComponent(name), options: .atomic)
            print("HUB-SHOT \(name)")
            #expect(!png.isEmpty)
        }
    }

    /// The real Social screen and the real feed with nothing loaded: the top bar, the
    /// night card, and the first-run states a new user meets (no friends, no photos).
    @Test func rendersSocialRootAndEmptyFeed() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = Self.outputDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let variants = [Variant(phone: .small, text: .large), Variant(phone: .large, text: .large),
                        Variant(phone: .small, text: .accessibility3)]
        for hubScene in [Scene.noNight, Scene.live] {
            for variant in variants {
                let state = Self.appState(for: hubScene)
                let friends = FriendsStore(appState: state)
                let root = SocialRootView()
                    .environmentObject(state)
                    .environmentObject(friends)
                    .environmentObject(HubInvitationStore())
                    .environmentObject(FirebaseManager.shared)
                    .environment(\.dynamicTypeSize, variant.text)
                    .preferredColorScheme(.dark)
                let rootImage = try await Self.render(root, phone: variant.phone, in: scene)
                let rootName = "social-root-\(hubScene.rawValue)-\(variant.label).png"
                try #require(rootImage.pngData()).write(to: directory.appendingPathComponent(rootName), options: .atomic)
                print("HUB-SHOT \(rootName)")

                let feed = NavigationStack {
                    FeedView(photoFeed: PhotoFeedStore(), isCovered: .constant(false), onAddFriend: {})
                }
                .environmentObject(state)
                .environmentObject(friends)
                .environmentObject(HubInvitationStore())
                .environmentObject(FirebaseManager.shared)
                .environment(\.dynamicTypeSize, variant.text)
                .preferredColorScheme(.dark)
                let feedImage = try await Self.render(feed, phone: variant.phone, in: scene)
                let feedName = "feed-empty-\(hubScene.rawValue)-\(variant.label).png"
                try #require(feedImage.pngData()).write(to: directory.appendingPathComponent(feedName), options: .atomic)
                print("HUB-SHOT \(feedName)")
            }
        }
    }

    // MARK: - Scenes

    private static let now = Date()

    private static func appState(for scene: Scene) -> AppState {
        let state = AppState(store: StoreManager())
        var profile = state.userProfile
        profile.sex = .female
        profile.weightKg = 62
        profile.showBACOnPhotos = true
        state.userProfile = profile
        state.entries = []
        state.waterEntries = []
        state.foodEntries = []
        guard scene != .noNight else {
            state.events = []
            return state
        }
        let start = now.addingTimeInterval(-95 * 60)
        var event = NightEvent(
            id: "shot-night", userId: state.currentUserId, name: nil, startTime: start, endTime: nil,
            drivingMode: scene == .driving, bacLimit: scene == .driving ? 0.03 : nil,
            notes: nil, aiReport: nil, createdAt: start
        )
        if scene == .driving { event.targetBAC = 0.04 }
        if scene == .incognito { event.incognito = true }
        state.events = [event]
        state.entries = [
            DrinkEntry(id: "d1", eventId: event.id, drinkTypeId: "beer", timestamp: start.addingTimeInterval(5 * 60),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil),
            DrinkEntry(id: "d2", eventId: event.id, drinkTypeId: "margarita", timestamp: now.addingTimeInterval(-50 * 60),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil),
            DrinkEntry(id: "d3", eventId: event.id, drinkTypeId: "margarita", timestamp: now.addingTimeInterval(-12 * 60),
                       quantity: 1, comment: nil, volumeOverrideMl: nil, abvOverride: nil),
        ]
        state.bacTick = now
        return state
    }

    private struct Photos {
        let back: URL
        let front: URL
        let backTwo: URL
    }

    private static func profile(_ uid: String, _ username: String, _ color: String) -> FriendProfile {
        FriendProfile(uid: uid, username: username, photoURL: nil, avatarColor: color)
    }

    private static func night(startedMinutesAgo: Double, endedMinutesAgo: Double? = nil) -> SharedNight {
        let start = now.addingTimeInterval(-startedMinutesAgo * 60)
        let end = endedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        return SharedNight(startedAt: start, endedAt: end, lastDrinkAt: end ?? now.addingTimeInterval(-5 * 60),
                           expiresAt: (end ?? now).addingTimeInterval(SharedNight.lifetime),
                           samples: [0, 0.02, 0.04, 0.05], drinks: [])
    }

    private static func post(_ id: String, owner: FriendProfile, night: SharedNight, takenMinutesAgo: Double,
                             main: URL, inset: URL?, drink: String?, icon: String?, number: Int,
                             bac: Double?) -> PhotoPost {
        PhotoPost(id: id, owner: owner.uid, startedAt: night.startedAtMs,
                  takenAt: now.addingTimeInterval(-takenMinutesAgo * 60),
                  mainURL: main, insetURL: inset, drinkName: drink, drinkIcon: icon,
                  drinkNumber: number, bac: bac)
    }

    private static func liveRow() -> [FeedItem] {
        [
            FeedItem(profile: profile("f1", "mariana", "#E86A92"), night: night(startedMinutesAgo: 70)),
            FeedItem(profile: profile("f2", "alejandro.fernandez_gonzalez", "#5AA9E6"), night: night(startedMinutesAgo: 40)),
            FeedItem(profile: profile("f3", "sofi", "#7FC8A9"), night: night(startedMinutesAgo: 300, endedMinutesAgo: 120)),
            FeedItem(profile: profile("f4", "diego", "#F0A830"), night: night(startedMinutesAgo: 600, endedMinutesAgo: 400)),
            FeedItem(profile: profile("f5", "valentina", "#B48EF0"), night: night(startedMinutesAgo: 30)),
        ]
    }

    private static func endedRow() -> [FeedItem] {
        [
            FeedItem(profile: profile("f3", "sofi", "#7FC8A9"), night: night(startedMinutesAgo: 300, endedMinutesAgo: 120)),
            FeedItem(profile: profile("f4", "diego", "#F0A830"), night: night(startedMinutesAgo: 600, endedMinutesAgo: 400)),
        ]
    }

    private static func posts(_ photos: Photos, includeMine: Bool) -> [PhotoFeedItem] {
        let mariana = profile("f1", "mariana", "#E86A92")
        let long = profile("f2", "alejandro.fernandez_gonzalez", "#5AA9E6")
        let sofi = profile("f3", "sofi", "#7FC8A9")
        let me = profile("me", "lorenzo", "#F0A830")
        let liveNight = night(startedMinutesAgo: 70)
        let longNight = night(startedMinutesAgo: 40)
        let endedNight = night(startedMinutesAgo: 300, endedMinutesAgo: 120)
        let myNight = night(startedMinutesAgo: 95)
        var items = [
            PhotoFeedItem(profile: mariana, night: liveNight,
                          post: post("p1", owner: mariana, night: liveNight, takenMinutesAgo: 4, main: photos.back,
                                     inset: photos.front, drink: "Margarita", icon: "restaurant", number: 3, bac: 0.061),
                          isMine: false),
            PhotoFeedItem(profile: long, night: longNight,
                          post: post("p2", owner: long, night: longNight, takenMinutesAgo: 25, main: photos.backTwo,
                                     inset: photos.front, drink: "Espresso Martini with an extra shot", icon: "wine",
                                     number: 12, bac: 0.142),
                          isMine: false),
            PhotoFeedItem(profile: sofi, night: endedNight,
                          post: post("p3", owner: sofi, night: endedNight, takenMinutesAgo: 190, main: photos.back,
                                     inset: nil, drink: "Beer", icon: "beer-outline", number: 2, bac: nil),
                          isMine: false),
            PhotoFeedItem(profile: sofi, night: endedNight,
                          post: post("p4", owner: sofi, night: endedNight, takenMinutesAgo: 295, main: photos.backTwo,
                                     inset: nil, drink: nil, icon: nil, number: 0, bac: nil),
                          isMine: false),
        ]
        if includeMine {
            items.insert(
                PhotoFeedItem(profile: me, night: myNight,
                              post: post("p0", owner: me, night: myNight, takenMinutesAgo: 1, main: photos.backTwo,
                                         inset: photos.front, drink: "Margarita", icon: "restaurant", number: 3,
                                         bac: 0.058),
                              isMine: true),
                at: 0)
        }
        return items
    }

    private static func pending(state: AppState, failed: Bool, id: String? = nil) -> QueuedPost {
        QueuedPost(photoId: id ?? (failed ? "q2" : "q1"), localAssetId: "missing-\(id ?? String(failed))", eventId: "shot-night",
                   startedAt: Int64(now.addingTimeInterval(-95 * 60).timeIntervalSince1970 * 1000),
                   takenAt: now.addingTimeInterval(failed ? -30 * 60 : -20),
                   drinkName: "Margarita", drinkIcon: "restaurant", drinkNumber: 3, bac: 0.058,
                   attempts: failed ? 8 : 1, nextAttemptAt: now.addingTimeInterval(30),
                   state: failed ? .failed : .waiting)
    }

    @ViewBuilder
    private static func content(for scene: Scene, state: AppState, photos: Photos, full: Bool) -> some View {
        let stack = LazyVStack(alignment: .leading, spacing: 18) {
            switch scene {
            case .invitation:
                invitationCard(title: "Margarita added", incognito: false, undo: true)
                invitationCard(title: "Espresso Martini with an extra shot added", incognito: true, undo: false)
            case .captureBar:
                ForEach(posts(photos, includeMine: false)) { item in
                    PhotoPostCard(item: item, now: now, onOpenThread: {}, onOpenNight: {},
                                  onOpenProfile: {}, onDelete: {}, onReport: {}, onBlock: {})
                }
            default:
                HubNightCard(onDrinkLogged: { _ in })
                // Incognito shows the row with every night over: "Out earlier".
                LiveNowRow(items: scene == .incognito ? endedRow() : liveRow(), now: now, onOpen: { _ in })
                if scene == .live {
                    FailedPostsRow(posts: [pending(state: state, failed: true, id: "f1"),
                                           pending(state: state, failed: true, id: "f2")])
                    PendingPostCard(post: pending(state: state, failed: false),
                                    profile: profile("me", "lorenzo", "#F0A830"), onDelete: {})
                    PendingPostCard(post: pending(state: state, failed: true),
                                    profile: profile("me", "lorenzo", "#F0A830"), onDelete: {})
                }
                ForEach(posts(photos, includeMine: scene == .live)) { item in
                    PhotoPostCard(item: item, now: now, onOpenThread: {}, onOpenNight: {},
                                  onOpenProfile: item.isMine ? nil : {}, onDelete: {}, onReport: {}, onBlock: {})
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)

        if full {
            VStack(spacing: 0) {
                stack
                Spacer(minLength: 0)
            }
            .background(AppColors.background)
        } else if scene == .captureBar {
            ScrollView { stack }
                .background(AppColors.background)
                .overlay(alignment: .bottom) {
                    HubCaptureBar(cameraHint: "", onCamera: {}, onDrink: {})
                        .padding(.bottom, CaptureBar.bottomMargin)
                }
        } else {
            ScrollView { stack }
                .background(AppColors.background)
        }
    }

    /// The invitation as HubNightCard shows it: inside the card's surface and outline.
    private static func invitationCard(title: String, incognito: Bool, undo: Bool) -> some View {
        let copy = PhotoPrompt.copy(drinkName: String(title.dropLast(" added".count)), incognito: incognito)
        return PhotoPromptCard(title: copy.title, message: copy.message,
                               onTakePhoto: {}, onDismiss: {}, onUndo: undo ? {} : nil)
            .padding(.horizontal, 16)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
            .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                // As the night card draws itself while its invitation is up: its border lit.
                RoundedRectangle(cornerRadius: 20).strokeBorder(AppColors.accent.opacity(0.7), lineWidth: 1)
            }
    }

    // MARK: - Sample photos

    /// Portrait photo stand-ins with some structure (a gradient, bright spots and
    /// a label) so a crop, an inset or a stamp's contrast shows up in the shot.
    private static func writeSamplePhotos() throws -> Photos {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hub-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func photo(_ name: String, size: CGSize, top: UIColor, bottom: UIColor, label: String) throws -> URL {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let cg = context.cgContext
                let colors = [top.cgColor, bottom.cgColor] as CFArray
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
                for i in 0..<14 {
                    let r = CGFloat(20 + (i * 37) % 90)
                    let x = CGFloat((i * 211) % Int(size.width))
                    let y = CGFloat((i * 157) % Int(size.height))
                    UIColor(white: 1, alpha: 0.18).setFill()
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                }
                // A bright band near the bottom, where the stamp chip sits.
                UIColor(white: 0.95, alpha: 0.85).setFill()
                cg.fill(CGRect(x: 0, y: size.height * 0.82, width: size.width, height: size.height * 0.1))
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: size.width / 9),
                    .foregroundColor: UIColor.white,
                ]
                (label as NSString).draw(at: CGPoint(x: size.width * 0.1, y: size.height * 0.4), withAttributes: attributes)
            }
            let url = folder.appendingPathComponent("\(name).jpg")
            try #require(image.jpegData(compressionQuality: 0.8)).write(to: url, options: .atomic)
            return url
        }
        return Photos(
            back: try photo("back", size: CGSize(width: 1080, height: 1440),
                            top: UIColor(red: 0.15, green: 0.1, blue: 0.35, alpha: 1),
                            bottom: UIColor(red: 0.85, green: 0.35, blue: 0.3, alpha: 1), label: "BACK"),
            front: try photo("front", size: CGSize(width: 540, height: 720),
                             top: UIColor(red: 0.1, green: 0.45, blue: 0.4, alpha: 1),
                             bottom: UIColor(red: 0.9, green: 0.8, blue: 0.4, alpha: 1), label: "FRONT"),
            backTwo: try photo("back2", size: CGSize(width: 1080, height: 1440),
                               top: UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1),
                               bottom: UIColor(red: 0.3, green: 0.3, blue: 0.5, alpha: 1), label: "NIGHT")
        )
    }

    // MARK: - Drawing

    private static func render<Content: View>(_ content: Content, phone: Phone,
                                              in scene: UIWindowScene,
                                              overlays: () -> [UIWindow] = { [] }) async throws -> UIImage {
        let bounds = CGRect(origin: .zero, size: phone.size)
        let window = PhoneWindow(windowScene: scene)
        window.phoneSafeArea = phone.safeArea
        window.frame = bounds
        window.overrideUserInterfaceStyle = .dark
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        let host = UIHostingController(rootView: content)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        // Time for layout and for AsyncImage to read the sample photos from disk.
        try await Task.sleep(for: .milliseconds(1800))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scene.screen.scale, max(1, (8192 / phone.size.height).rounded(.down)))
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        var drew = false
        let above = overlays().filter { !$0.isHidden }
        let image = renderer.image { _ in
            drew = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
            // Windows the app draws over its own (the toast window), where they sit on screen.
            for overlay in above {
                _ = overlay.drawHierarchy(in: overlay.frame, afterScreenUpdates: true)
            }
        }
        if drew, !phone.isFull { return image }
        // Taller than the simulator's screen: drawHierarchy can come back cut off, so
        // draw the layer tree (no blurs or materials) as well and keep both.
        let layers = renderer.image { context in window.layer.render(in: context.cgContext) }
        if !drew { return layers }
        let directory = outputDirectory()
        let stamp = UUID().uuidString.prefix(6)
        try? layers.pngData()?.write(to: directory.appendingPathComponent("layers-\(stamp).png"))
        return image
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

    private static func outputDirectory() -> URL {
        #if targetEnvironment(simulator)
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build", isDirectory: true)
            .appendingPathComponent("paywall-shots", isDirectory: true)
            .appendingPathComponent("hub", isDirectory: true)
        #else
        return FileManager.default.temporaryDirectory.appendingPathComponent("hub-shots-out", isDirectory: true)
        #endif
    }
}
