//
//  DesignSystemGalleryTests.swift
//  siptrackTests
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the design system for a look without a device: the tokens, every component, and
/// three screens of the approved mockup put together from them, each at the default text
/// size and at a large accessibility one. The PNGs land in `build/screenshots/design-system/`,
/// uploaded with the `screenshots` artifact. Only a missing image fails; how they look is
/// for a person, against the mockup.
@Suite(.serialized)
@MainActor
struct DesignSystemGalleryTests {
    private static let width: CGFloat = 375
    /// Taller than any page; a page that reports more is drawn cut.
    private static let maxHeight: CGFloat = 6000

    private static let sizes: [(name: String, text: DynamicTypeSize)] = [
        ("default", .large),
        ("ax3", .accessibility3),
    ]

    @Test func rendersTheGallery() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let directory = try Self.outputDirectory()
        for page in Self.pages {
            for size in Self.sizes {
                let image = try await Self.render(page.view, text: size.text, in: scene)
                try Self.save(image, as: "\(page.name)-\(size.name).png", in: directory)
            }
        }
    }

    /// A pill draws 30 pt tall and takes touches over 44: that extra must not make its row
    /// any taller than a row without one.
    @Test func aPillDoesNotMakeItsRowTaller() async throws {
        let connected = await Self.windowScene()
        let scene = try #require(connected, "Tests must run hosted in the app")
        let plain = SizeProbe()
        let withPill = SizeProbe()
        let pill = SizeProbe()
        let rows = VStack(spacing: DSSpacing.m) {
            DSListRow("Diego Ruiz", subtitle: Text("In your contacts"), leading: {
                DSAvatar(name: "Diego Ruiz", colorHex: "#FFD27A")
            })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { plain.size = $0 }
            DSListRow("Diego Ruiz", subtitle: Text("In your contacts")) {
                DSAvatar(name: "Diego Ruiz", colorHex: "#FFD27A")
            } trailing: {
                Button("Add") {}
                    .buttonStyle(.dsPill)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { pill.size = $0 }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { withPill.size = $0 }
        }
        _ = try await Self.render(AnyView(rows), text: .large, in: scene)
        #expect(plain.size.height >= DSSize.row)
        #expect(abs(withPill.size.height - plain.size.height) < 0.5,
                "A row with a pill is \(withPill.size.height) tall, one without is \(plain.size.height)")
        #expect(abs(pill.size.height - DSSize.pill) < 0.5, "The pill lays out \(pill.size.height) tall")
    }

    // MARK: - Pages

    private static var pages: [(name: String, view: AnyView)] {
        [
            ("tokens-color", AnyView(GalleryPage("Color") { GalleryColors() })),
            ("tokens-type", AnyView(GalleryPage("Type") { GalleryType() })),
            ("tokens-spacing-radius", AnyView(GalleryPage("Spacing and radius") { GallerySpacingAndRadius() })),
            ("buttons", AnyView(GalleryPage("Buttons") { GalleryButtons() })),
            ("icon-button", AnyView(GalleryPage("Icon button") { GalleryIconButtons() })),
            ("list", AnyView(GalleryPage("List group and row") { GalleryList() })),
            ("section-label", AnyView(GalleryPage("Section label") { GallerySectionLabels() })),
            ("stat", AnyView(GalleryPage("Stat: hero and cell") { GalleryStats() })),
            ("segmented-control", AnyView(GalleryPage("Segmented control") { GallerySegmentedControls() })),
            ("search-field", AnyView(GalleryPage("Search field") { GallerySearchFields() })),
            ("avatar", AnyView(GalleryPage("Avatar") { GalleryAvatars() })),
            ("empty-state", AnyView(GalleryPage("Empty state") { GalleryEmptyStates() })),
            ("screen-friends", AnyView(GalleryPage("Mockup: Friends") { GalleryFriendsScreen() })),
            ("screen-stats", AnyView(GalleryPage("Mockup: Stats") { GalleryStatsScreen() })),
            ("screen-settings", AnyView(GalleryPage("Mockup: Settings and buttons") { GallerySettingsScreen() })),
        ]
    }

    // MARK: - Drawing

    /// A view's size, as laid out.
    private final class SizeProbe {
        var size = CGSize.zero
    }

    private final class FlatWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }

    /// The page at its own height, on the app's background.
    private static func render(_ page: AnyView, text: DynamicTypeSize,
                               in scene: UIWindowScene) async throws -> UIImage {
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
        try await Task.sleep(for: .milliseconds(500))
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
        print("DESIGN-SYSTEM-SHOT \(name) \(Int(image.size.width))x\(Int(image.size.height))")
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
            .appendingPathComponent("design-system", isDirectory: true)
        #else
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("design-system-shots", isDirectory: true)
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

// MARK: - Page frame

/// One page of the gallery: what it shows, then the thing itself.
private struct GalleryPage<Content: View>: View {
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            Text(title)
                .dsText(.footnote, weight: .medium)
                .foregroundStyle(DSColor.textTertiary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSSpacing.m)
    }
}

/// A note under one example, saying what it is.
private struct GalleryNote: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .dsText(.footnote)
            .foregroundStyle(DSColor.textTertiary)
    }
}

// MARK: - Tokens

private struct GalleryColors: View {
    private let swatches: [(name: String, value: String, color: Color)] = [
        ("background", "#000000", DSColor.background),
        ("surface", "#1C1C1E", DSColor.surface),
        ("surfaceRaised", "#2C2C2E", DSColor.surfaceRaised),
        ("separator", "white 8%", DSColor.separator),
        ("textPrimary", "#FFFFFF", DSColor.textPrimary),
        ("textSecondary", "62%", DSColor.textSecondary),
        ("textTertiary", "32%", DSColor.textTertiary),
        ("accent", "#F0A830", DSColor.accent),
        ("success", "#30D158", DSColor.success),
        ("danger", "#FF453A", DSColor.danger),
        ("water", "#40AAFF", DSColor.water),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            ForEach(swatches.indices, id: \.self) { index in
                HStack(spacing: DSSpacing.s) {
                    RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
                        .fill(swatches[index].color)
                        .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                        .overlay {
                            RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
                                .strokeBorder(DSColor.textTertiary, lineWidth: DSSize.hairline)
                        }
                    // Side by side while both fit on a line; the value under the name when
                    // large text leaves no room.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: DSSpacing.xs) {
                            name(swatches[index].name)
                            Spacer(minLength: DSSpacing.xs)
                            value(swatches[index].value)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            name(swatches[index].name)
                            value(swatches[index].value)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .dsText(.body)
            .foregroundStyle(DSColor.textPrimary)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .dsText(.footnote)
            .monospacedDigit()
            .foregroundStyle(DSColor.textSecondary)
    }
}

private struct GalleryType: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            ForEach(DSTextStyle.allCases, id: \.self) { style in
                VStack(alignment: .leading, spacing: 0) {
                    Text(sample(style))
                        .dsText(style)
                        .monospacedDigit()
                        .foregroundStyle(DSColor.textPrimary)
                    GalleryNote("\(String(describing: style)) · \(Int(style.size))")
                }
            }
        }
    }

    private func sample(_ style: DSTextStyle) -> String {
        switch style {
        case .display: "0.070%"
        case .largeTitle: "Screen title"
        case .title: "Section title"
        case .headline: "Row title · button"
        case .body: "Body text for reading"
        case .footnote: "Secondary detail"
        case .caption: "Section label"
        }
    }
}

private struct GallerySpacingAndRadius: View {
    private let steps: [(name: String, value: CGFloat)] = [
        ("xxs 4", DSSpacing.xxs), ("xs 8", DSSpacing.xs), ("s 12", DSSpacing.s),
        ("m 16", DSSpacing.m), ("l 24", DSSpacing.l), ("xl 32", DSSpacing.xl),
    ]
    private let radii: [(name: String, value: CGFloat)] = [
        ("inner 8", DSRadius.inner), ("control 12", DSRadius.control), ("card 20", DSRadius.card),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                ForEach(steps.indices, id: \.self) { index in
                    HStack(spacing: DSSpacing.s) {
                        DSColor.accent
                            .frame(width: steps[index].value, height: DSSpacing.m)
                            // One column for the bars, so the names line up.
                            .frame(width: DSSpacing.xl, alignment: .leading)
                        GalleryNote(steps[index].name)
                    }
                }
            }
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                ForEach(radii.indices, id: \.self) { index in
                    HStack(spacing: DSSpacing.s) {
                        RoundedRectangle(cornerRadius: radii[index].value, style: .continuous)
                            .fill(DSColor.surfaceRaised)
                            .frame(width: DSSize.row, height: DSSize.touchTarget)
                        GalleryNote(radii[index].name)
                    }
                }
                HStack(spacing: DSSpacing.s) {
                    Capsule()
                        .fill(DSColor.surfaceRaised)
                        .frame(width: DSSize.row, height: DSSize.touchTarget)
                    GalleryNote("capsule")
                }
            }
        }
    }
}

// MARK: - Components

private struct GalleryButtons: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            Button("Primary button") {}
                .buttonStyle(.dsPrimary)
            Button("Secondary button") {}
                .buttonStyle(.dsSecondary)
            Button("Log out") {}
                .buttonStyle(.dsDestructive)
            Button("Primary, disabled") {}
                .buttonStyle(.dsPrimary)
                .disabled(true)
            GalleryNote("Pills, on a surface and on the background")
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                Button("Add") {}
                    .buttonStyle(.dsPill)
                Button("Accept") {}
                    .buttonStyle(.dsPill(.primary))
                Button("Pending") {}
                    .buttonStyle(.dsPill)
                    .disabled(true)
            }
            .padding(DSSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            Button("End") {}
                .buttonStyle(.dsPill(.destructive))
        }
    }
}

private struct GalleryIconButtons: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            HStack(spacing: DSSpacing.m) {
                DSIconButton(systemName: "chevron.left", label: "Back") {}
                DSIconButton(systemName: "xmark", label: "Close") {}
                DSIconButton(systemName: "square.and.arrow.up", label: "Share") {}
                DSIconButton(systemName: "plus", label: "Add") {}
            }
            GalleryNote("Small, on a surface")
            HStack(spacing: DSSpacing.m) {
                DSIconButton(systemName: "xmark", label: "Decline", size: .small, fill: .raised) {}
                DSIconButton(systemName: "ellipsis", label: "More", size: .small, fill: .raised) {}
            }
            .padding(DSSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        }
    }
}

private struct GalleryList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSListGroup {
                DSListRow("Mariana", subtitle: Text("@marianag"), titleWeight: .semibold) {
                    DSAvatar(name: "Mariana", colorHex: "#8FD3FF")
                } trailing: {
                    HStack(spacing: DSSpacing.xs) {
                        Button("Accept") {}
                            .buttonStyle(.dsPill(.primary))
                        DSIconButton(systemName: "xmark", label: "Decline", size: .small, fill: .raised) {}
                    }
                }
                DSListRow("Diego Ruiz", subtitle: Text("In your contacts"), titleWeight: .semibold) {
                    DSAvatar(name: "Diego Ruiz", colorHex: "#FFD27A")
                } trailing: {
                    Button("Add") {}
                        .buttonStyle(.dsPill)
                }
                DSListRow("Ana Paula", subtitle: GalleryText.live(night: "Night Out"), titleWeight: .semibold,
                          accessory: .chevron, leading: {
                    DSAvatar(name: "Ana Paula", colorHex: "#C7B8FF")
                })
                DSListRow("A very long display name that does not fit on one line",
                          subtitle: Text("@a_username_that_is_long_too"), titleWeight: .semibold) {
                    DSAvatar(name: "A very long name", colorHex: "#9BE5B0")
                } trailing: {
                    Button("Invite") {}
                        .buttonStyle(.dsPill)
                }
            }
            DSListGroup {
                DSListRow("Edit profile", size: .compact, accessory: .chevron, leading: {
                    DSIconTile(systemName: "person")
                })
                DSListRow("Water on both nights", subtitle: Text("A first for you"), leading: {
                    DSIconTile(systemName: "drop", tint: DSColor.water)
                })
                DSListRow("Invite friends", subtitle: Text("Link and QR code"), titleWeight: .semibold) {
                    DSIconTile(systemName: "qrcode", style: .inverted)
                } trailing: {
                    Button("Share") {}
                        .buttonStyle(.dsPill(.primary))
                }
            }
            DSListGroup {
                DSListRow("Weight", size: .compact, trailing: {
                    DSListValue("72 kg")
                })
                DSListRow("Sex", size: .compact, accessory: .chevron, trailing: {
                    DSListValue("Male")
                })
                DSListRow("Red wine", size: .compact, trailing: {
                    DSListValue("11:52 PM")
                })
                DSListRow("Beer", size: .compact, accessory: .symbol("line.3.horizontal"), leading: {
                    DSIconTile(systemName: "mug")
                })
            }
            DSListGroup {
                DSListRow("Never use it to decide to drive",
                          subtitle: Text("Your real level can be higher than the estimate, and it changes from one day to the next."),
                          subtitleLineLimit: nil)
                Button {} label: {
                    DSListRow("A row that is a button", size: .compact, accessory: .chevron)
                }
                .buttonStyle(.dsListRow)
            }
        }
    }
}

private struct GallerySectionLabels: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel("Requests · 1")
            DSListGroup {
                DSListRow("Row", size: .compact)
            }
            DSSectionLabel("From your contacts", actionTitle: "See all") {}
            DSListGroup {
                DSListRow("Row", size: .compact)
            }
        }
    }
}

private struct GalleryStats: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSStatHero(label: "Average BAC", value: "0.082%", detail: Text("Impaired · across 46 nights"))
            DSStatGrid {
                DSStatCell(value: "46", label: "Nights")
                DSStatCell(value: "256", label: "Drinks")
                DSStatCell(value: "5.6", label: "Drinks per night")
                DSStatCell(value: "46 min", label: "Per drink")
                DSStatCell(value: "5,503 g", label: "Alcohol")
                DSStatCell(value: "46,613", label: "Calories")
            }
            DSStatHero(label: "Drinks per night", value: "4.2", detail: Text("5.1 last month"), tone: .neutral)
            DSStatGrid {
                DSStatCell(value: "4", label: "Drinks")
                DSStatCell(value: "1 of 4", label: "Water", tone: .water)
                DSStatCell(value: "0.094%", label: "Peak", tone: .alcohol)
            }
            HStack(spacing: DSSpacing.l) {
                DSStatInline("Drink", value: "4")
                DSStatInline("Out", value: "2:04")
                DSStatInline("BAC", value: "0.05", order: .valueFirst, tone: .alcohol)
            }
        }
    }
}

private struct GallerySegmentedControls: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSSegmentedControl<Int>(selection: .constant(0),
                               segments: [(0, "All time"), (1, "Monthly"), (2, "Compare")])
            DSSegmentedControl<Int>(selection: .constant(2),
                               segments: [(0, "Weekly"), (1, "Monthly"), (2, "Comparison")])
            DSSegmentedControl<Int>(selection: .constant(0),
                               segments: [(0, "Week"), (1, "2 weeks"), (2, "Month"), (3, "Custom")])
        }
    }
}

private struct GallerySearchFields: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            DSSearchField(text: .constant(""), prompt: "Search by username")
            DSSearchField(text: .constant("mari"), prompt: "Search by username")
        }
    }
}

private struct GalleryAvatars: View {
    private let people: [(name: String, color: String)] = [
        ("Mariana", "#8FD3FF"), ("Diego", "#FFD27A"), ("Ana", "#C7B8FF"), ("Santi", "#9BE5B0"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            HStack(spacing: DSSpacing.s) {
                ForEach(people.indices, id: \.self) { index in
                    DSAvatar(name: people[index].name, colorHex: people[index].color)
                }
            }
            GalleryNote("A deep colour takes a white letter; no colour stored")
            HStack(spacing: DSSpacing.s) {
                DSAvatar(name: "Lorenzo", colorHex: "#3A2A8C")
                DSAvatar(name: "@marco", colorHex: "#B71540")
                DSAvatar(name: "Lu", colorHex: "")
            }
            GalleryNote("Large")
            HStack(spacing: DSSpacing.s) {
                DSAvatar(name: "Lorenzo", colorHex: "#C7B8FF", size: .large)
                DSAvatar(name: "Lorenzo", colorHex: "", size: .large)
            }
        }
    }
}

private struct GalleryEmptyStates: View {
    var body: some View {
        VStack(spacing: DSSpacing.m) {
            DSEmptyState(systemImage: "person.2", title: "No friends yet",
                         message: "Invite the people you go out with.") {
                Button("Invite friends") {}
                    .buttonStyle(.dsPrimary)
            }
            DSSeparator()
            DSEmptyState(title: "No one found for \"marianx\".")
        }
    }
}

// MARK: - The mockup's screens

private enum GalleryText {
    /// "Live" in green, then the night's name.
    static func live(night: String) -> Text {
        Text("\(Text("● Live").fontWeight(.semibold).foregroundStyle(DSColor.success)) · \(night)")
    }
}

/// A screen's top bar: a button, a title, and room where a second button would go.
private struct GalleryNavigationBar: View {
    private let title: String

    init(_ title: String = "") {
        self.title = title
    }

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            DSIconButton(systemName: "chevron.left", label: "Back") {}
            Text(title)
                .dsText(.headline)
                .foregroundStyle(DSColor.textPrimary)
                .frame(maxWidth: .infinity)
            Color.clear
                .frame(width: DSSize.iconButton, height: DSSize.iconButton)
        }
    }
}

private struct GalleryFriendsScreen: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Friends")
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .padding(.bottom, DSSpacing.s)
            DSSearchField(text: .constant(""), prompt: "Search by username")
            DSListGroup {
                DSListRow("Invite friends", subtitle: Text("Link and QR code"), titleWeight: .semibold) {
                    DSIconTile(systemName: "qrcode", style: .inverted)
                } trailing: {
                    Button("Share") {}
                        .buttonStyle(.dsPill(.primary))
                }
            }
            .padding(.top, DSSpacing.s)
            DSSectionLabel("Requests · 1")
            DSListGroup {
                DSListRow("Mariana", subtitle: Text("@marianag"), titleWeight: .semibold) {
                    DSAvatar(name: "Mariana", colorHex: "#8FD3FF")
                } trailing: {
                    HStack(spacing: DSSpacing.xs) {
                        Button("Accept") {}
                            .buttonStyle(.dsPill(.primary))
                        DSIconButton(systemName: "xmark", label: "Decline", size: .small, fill: .raised) {}
                    }
                }
            }
            DSSectionLabel("From your contacts", actionTitle: "See all") {}
            DSListGroup {
                DSListRow("Diego Ruiz", subtitle: Text("In your contacts"), titleWeight: .semibold) {
                    DSAvatar(name: "Diego Ruiz", colorHex: "#FFD27A")
                } trailing: {
                    Button("Add") {}
                        .buttonStyle(.dsPill)
                }
                DSListRow("Santi", subtitle: Text("Not on Tracksip yet"), titleWeight: .semibold) {
                    DSAvatar(name: "Santi", colorHex: "#9BE5B0")
                } trailing: {
                    Button("Invite") {}
                        .buttonStyle(.dsPill)
                }
            }
            DSSectionLabel("Your friends · 12")
            DSListGroup {
                DSListRow("Ana Paula", subtitle: GalleryText.live(night: "Night Out"), titleWeight: .semibold,
                          accessory: .chevron, leading: {
                    DSAvatar(name: "Ana Paula", colorHex: "#C7B8FF")
                })
            }
        }
    }
}

private struct GalleryStatsScreen: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GalleryNavigationBar()
            Text("Stats")
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .padding(.top, DSSpacing.xs)
                .padding(.bottom, DSSpacing.s)
            DSSegmentedControl<Int>(selection: .constant(0),
                               segments: [(0, "All time"), (1, "Monthly"), (2, "Compare")])
                .padding(.bottom, DSSpacing.m)
            DSStatHero(label: "Average BAC", value: "0.082%", detail: Text("Impaired · across 46 nights"))
            DSStatGrid {
                DSStatCell(value: "46", label: "Nights")
                DSStatCell(value: "256", label: "Drinks")
                DSStatCell(value: "5.6", label: "Drinks per night")
                DSStatCell(value: "46 min", label: "Per drink")
                DSStatCell(value: "5,503 g", label: "Alcohol")
                DSStatCell(value: "46,613", label: "Calories")
            }
            .padding(.top, DSSpacing.m)
        }
    }
}

private struct GallerySettingsScreen: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GalleryNavigationBar("Settings")
            DSSectionLabel("Account")
            DSListGroup {
                DSListRow("Edit profile", accessory: .chevron, leading: {
                    DSIconTile(systemName: "person")
                })
                DSListRow("Body & limits", accessory: .chevron, leading: {
                    DSIconTile(systemName: "scalemass")
                })
            }
            DSSectionLabel("Preferences")
            DSListGroup {
                DSListRow("Notifications", accessory: .chevron, leading: {
                    DSIconTile(systemName: "bell")
                })
                DSListRow("Coach & reports", accessory: .chevron, leading: {
                    DSIconTile(systemName: "sparkles")
                })
                DSListRow("Privacy", accessory: .chevron, leading: {
                    DSIconTile(systemName: "lock.shield")
                })
            }
            VStack(spacing: DSSpacing.s) {
                Button("Log out") {}
                    .buttonStyle(.dsDestructive)
                Button("Primary button") {}
                    .buttonStyle(.dsPrimary)
                Button("Secondary button") {}
                    .buttonStyle(.dsSecondary)
            }
            .padding(.top, DSSpacing.l)
        }
    }
}
