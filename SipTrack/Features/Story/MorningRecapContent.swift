import SwiftUI
import UIKit

/// The morning after a night: the night's photos one at a time, then the night in numbers.
/// Each photo fills the screen and carries one thin strip: the level, the drink and the
/// time. Tapped through like a story: the right of the screen goes on, the left back. Every
/// tap counts, however fast: the photos on either side are already loaded. A photo whose
/// big and small shots are kept apart is edited for the video right here: its small one
/// tapped to swap, dragged to a corner, or dropped on the trash that rises while it is held.
struct MorningRecapContent: View {
    struct Model {
        struct Heading {
            /// "Fri, Dec 20".
            let date: String
            /// "14 photos · 6 drinks · 6h 12m out".
            let line: String
        }

        struct Photo: Identifiable {
            enum Label: String {
                case firstDrink = "First drink"
                case peak = "Peak of the night"
                case lastPhoto = "Last photo"
            }

            let id: String
            let timestamp: Date
            var label: Label?
            let bac: Double
            /// "0.064".
            let bacText: String
            let stage: String
            let drinkNumber: Int
            /// "Mezcal tonic", or "No drinks yet".
            let drinkName: String
            /// "11:42" and "PM".
            let time: String
            let period: String
        }

        struct Stat {
            let value: String
            let label: String
            var detail: String? = nil
            var tone: DSStatTone = .neutral
        }

        /// "Friday Night".
        let title: String
        let heading: Heading
        let photos: [Photo]
        let curve: [(date: Date, value: Double)]
        let curveStart: Date
        let curveEnd: Date
        let stats: [Stat]
        /// The morning notification opened it: it ends on "How are you feeling?".
        var offersCheckIn: Bool

        var pages: [Page] { photos.indices.map { .photo($0) } + [.summary] }
    }

    struct Actions {
        var close: () -> Void = {}
        var checkIn: () -> Void = {}
        /// Makes the recap's video and opens the share sheet; nil hides Share.
        var share: (() -> Void)? = nil
    }

    enum Page: Hashable {
        case photo(Int), summary
    }

    let model: Model
    var actions = Actions()
    var openingImage: UIImage?
    var loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = { _, _ in AsyncStream { $0.finish() } }
    /// What the video does with each photo's small one.
    @Binding var edits: [String: RecapShotEdit]
    /// A photo's big and small shots apart; nil when it only has them as one.
    var loadParts: (String) async -> (main: UIImage, inset: UIImage)? = { _ in nil }
    @State private var index: Int
    @State private var images: [String: UIImage] = [:]
    @State private var parts: [String: (main: UIImage, inset: UIImage)] = [:]
    @State private var confirmsRemoval = false
    /// A small photo is held: the header and strip fade, leaving the photo and the trash.
    @State private var holding = false
    @State private var size = CGSize.zero
    @Environment(\.playHaptic) private var playHaptic

    /// - Parameters:
    ///   - start: The page it opens on, the first photo by default; a photo by its id opens
    ///     on that photo, with `openingImage` already drawn.
    init(model: Model, actions: Actions = Actions(), start: Page = .photo(0), openingPhotoId: String? = nil,
         openingImage: UIImage? = nil,
         loadPhoto: @escaping (String, CGSize) -> AsyncStream<UIImage> = { _, _ in AsyncStream { $0.finish() } },
         edits: Binding<[String: RecapShotEdit]> = .constant([:]),
         loadParts: @escaping (String) async -> (main: UIImage, inset: UIImage)? = { _ in nil }) {
        self.model = model
        self.actions = actions
        self.openingImage = openingImage
        self.loadPhoto = loadPhoto
        _edits = edits
        self.loadParts = loadParts
        let photo = openingPhotoId.flatMap { id in model.photos.firstIndex { $0.id == id } }
        _index = State(initialValue: model.pages.firstIndex(of: photo.map { .photo($0) } ?? start) ?? 0)
        if let openingPhotoId, let openingImage { _images = State(initialValue: [openingPhotoId: openingImage]) }
    }

    private var pages: [Page] { model.pages }

    var body: some View {
        let pages = pages
        let current = min(index, pages.count - 1)
        ZStack {
            DSColor.background.ignoresSafeArea()
            backdrop(pages[current])
            tapZones(count: pages.count)
            VStack(alignment: .leading, spacing: 0) {
                top(current: current, count: pages.count)
                Spacer(minLength: DSSpacing.l)
                overlay(pages[current])
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.top, DSSpacing.xs)
            .padding(.bottom, DSSpacing.m)
            .opacity(holding ? 0 : 1)
            .animation(DSMotion.fade, value: holding)
            // Over the strip: the trash it is dropped on rises from the bottom.
            if let id = editable(pages[current]), let shot = parts[id] {
                RecapShotInset(parts: shot, edit: edit(id), remove: { confirmsRemoval = true },
                               holding: $holding).id(id)
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .confirmationDialog("Remove the small photo from the video?", isPresented: $confirmsRemoval,
                            titleVisibility: .visible) {
            Button("Remove from video", role: .destructive) {
                if let id = editable(pages[current]) { edits[id, default: .init()].keepsInset = false }
            }
        } message: {
            Text("You can't undo this: the video will stay like this, with only the big photo. Your photos aren't deleted.")
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        // Waits for the size, so the first photos are not loaded at a single pixel.
        .task(id: PhotoWindow(page: current, size: size)) { await loadPhotos(around: current, in: pages) }
    }

    // MARK: Pages

    @ViewBuilder
    private func backdrop(_ page: Page) -> some View {
        if case .photo(let i) = page, let image = big(model.photos[i].id) {
            RecapBackdrop(image: image)
                .id(model.photos[i].id)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private func overlay(_ page: Page) -> some View {
        switch page {
        case .photo(let i): RecapPhotoStrip(photo: model.photos[i])
        case .summary: summary
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(model.title)
                            .dsText(.largeTitle, color: DSColor.textPrimary)
                        Text(model.heading.line)
                            .dsText(.body, color: DSColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    DSSparkline(values: model.curve, marks: model.photos.map(\.timestamp),
                                from: model.curveStart, to: model.curveEnd)
                    DSStatGrid {
                        ForEach(model.stats.indices, id: \.self) { i in
                            let stat = model.stats[i]
                            DSStatCell(value: stat.value, label: stat.label, detail: stat.detail, tone: stat.tone)
                        }
                    }
                }
                .padding(.top, DSSpacing.l)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: DSSpacing.s) {
                if model.offersCheckIn {
                    Button(MorningPlanDisplay.checkInTitle, action: actions.checkIn)
                        .buttonStyle(.dsPrimary)
                    Button("Not now", action: actions.close)
                        .buttonStyle(.dsSecondary)
                } else {
                    Button("Done", action: actions.close)
                        .buttonStyle(.dsPrimary)
                    if let share = actions.share {
                        Button(action: share) {
                            Label("Share video", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.dsSecondary)
                    }
                }
            }
        }
    }

    // MARK: Editing

    /// The photo on `page`, when its small one is there to edit.
    private func editable(_ page: Page) -> String? {
        guard case .photo(let i) = page, parts[model.photos[i].id] != nil,
              edits[model.photos[i].id]?.keepsInset != false else { return nil }
        return model.photos[i].id
    }

    /// The big photo as the video will show it: the small one when swapped, the photo with
    /// both when its shots are not apart.
    private func big(_ id: String) -> UIImage? {
        guard let shot = parts[id] else { return images[id] }
        return edits[id]?.swapped == true ? shot.inset : shot.main
    }

    private func edit(_ id: String) -> Binding<RecapShotEdit> {
        Binding(get: { edits[id] ?? .init() }, set: { edits[id] = $0 })
    }

    // MARK: Moving

    private func top(current: Int, count: Int) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            HStack(spacing: DSSpacing.xxs) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(DSColor.textPrimary.opacity(i <= current ? 1 : 0.3))
                        .frame(height: DSSize.progressLine)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recap")
            .accessibilityValue("Page \(current + 1) of \(count)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(by: 1)
                case .decrement: move(by: -1)
                @unknown default: break
                }
            }
            HStack(spacing: DSSpacing.s) {
                // The summary carries the name in large.
                RecapHeading(title: model.title, date: model.heading.date)
                    .opacity(pages[current] == .summary ? 0 : 1)
                Spacer(minLength: 0)
                if let share = actions.share {
                    DSIconButton(systemName: "square.and.arrow.up", label: "Share video", size: .small,
                                 action: share)
                }
                DSIconButton(systemName: "xmark", label: "Close", size: .small, action: actions.close)
            }
        }
    }

    private func tapZones(count: Int) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                tapZone("Previous", by: -1)
                    .frame(width: geometry.size.width * 0.35)
                tapZone("Next", by: 1)
            }
        }
        .ignoresSafeArea()
    }

    private func tapZone(_ label: LocalizedStringKey, by step: Int) -> some View {
        Button { move(by: step) } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    /// From the page the recap is on now, not the one last drawn: a second tap before the
    /// screen catches up still moves another page.
    private func move(by step: Int) {
        let pages = pages
        let current = min(index, pages.count - 1)
        let target = current + step
        guard pages.indices.contains(target) else { return }
        withAnimation(DSMotion.fade) { index = target }
        playHaptic(.storyAdvance(bacDelta: abs(bac(of: pages[target]) - bac(of: pages[current]))))
    }

    private func bac(of page: Page) -> Double {
        if case .photo(let i) = page { return model.photos[i].bac }
        return 0
    }

    /// The page's photo first, then the next two and the one before; the others are let go.
    /// Taps run ahead of the loading, so a neighbour is usually there before it is shown.
    /// The first picture of a photo fades in; one that takes its place is swapped at once.
    private func loadPhotos(around current: Int, in pages: [Page]) async {
        guard size.width > 0, size.height > 0 else { return }
        let ids = [current, current + 1, current + 2, current - 1].filter(pages.indices.contains)
            .compactMap { i -> String? in
                if case .photo(let p) = pages[i] { return model.photos[p].id }
                return nil
            }
        images = images.filter { ids.contains($0.key) }
        for id in ids {
            if parts[id] == nil, let shot = await loadParts(id) {
                guard !Task.isCancelled else { return }
                withAnimation(images[id] == nil ? DSMotion.fade : nil) { parts[id] = shot }
            }
            guard images[id] == nil || images[id] === openingImage else { continue }
            // `loadPhoto` takes the screen in points and loads it at the phone's scale.
            for await image in loadPhoto(id, size) {
                guard !Task.isCancelled else { return }
                withAnimation(images[id] == nil ? DSMotion.fade : nil) { images[id] = image }
            }
        }
    }

    /// "Photo at 11:42 PM. Drink 4, Mezcal tonic. 0.064 percent, Tipsy."
    static func spoken(_ photo: Model.Photo) -> String {
        [photo.label.map { String(localized: String.LocalizationValue($0.rawValue)) },
         String(localized: "Photo at \(photo.time) \(photo.period)").trimmingCharacters(in: .whitespaces),
         String(localized: "Drink \(photo.drinkNumber), \(photo.drinkName)"),
         "\(BACFormat.spoken(photo.bac)), \(photo.stage)"]
            .compactMap { $0 }.map(\.sentence).joined(separator: " ")
    }
}

/// What the photos around a page are loaded for: the page, at the screen's size.
private struct PhotoWindow: Equatable {
    let page: Int
    let size: CGSize
}
