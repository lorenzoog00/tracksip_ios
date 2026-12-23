import SwiftUI
import UIKit

/// The morning after a night: a cover, the night's photos one at a time, then the night in
/// numbers. Each photo fills the screen and carries one thin strip: the level, the drink
/// and the time. Tapped through like a story: the right of the screen goes on, the left back.
struct MorningRecapContent: View {
    struct Model {
        struct Cover {
            /// "Fri, Dec 20".
            let date: String
            /// "14 photos · 6 drinks · 6h 12m out".
            let line: String
            let photoId: String?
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
        let cover: Cover
        let photos: [Photo]
        let curve: [(date: Date, value: Double)]
        let curveStart: Date
        let curveEnd: Date
        let stats: [Stat]
        /// The morning notification opened it: it ends on "How are you feeling?".
        var offersCheckIn: Bool

        var pages: [Page] { [.cover] + photos.indices.map { .photo($0) } + [.summary] }
    }

    struct Actions {
        var close: () -> Void = {}
        var checkIn: () -> Void = {}
    }

    enum Page: Hashable {
        case cover, photo(Int), summary
    }

    let model: Model
    var actions = Actions()
    var openingImage: UIImage?
    var loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = { _, _ in AsyncStream { $0.finish() } }
    @State private var index: Int
    @State private var images: [String: UIImage] = [:]
    @State private var size = CGSize.zero
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic

    /// - Parameters:
    ///   - start: The page it opens on; a photo by its id opens on that photo, with
    ///     `openingImage` already drawn.
    init(model: Model, actions: Actions = Actions(), start: Page = .cover, openingPhotoId: String? = nil,
         openingImage: UIImage? = nil,
         loadPhoto: @escaping (String, CGSize) -> AsyncStream<UIImage> = { _, _ in AsyncStream { $0.finish() } }) {
        self.model = model
        self.actions = actions
        self.openingImage = openingImage
        self.loadPhoto = loadPhoto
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
            tapZones(current: current, count: pages.count)
            VStack(alignment: .leading, spacing: 0) {
                top(current: current, count: pages.count)
                Spacer(minLength: DSSpacing.l)
                overlay(pages[current])
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.top, DSSpacing.xs)
            .padding(.bottom, DSSpacing.m)
        }
        .foregroundStyle(DSColor.textPrimary)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .task(id: current) { await loadPhotos(around: current, in: pages) }
    }

    // MARK: Pages

    @ViewBuilder
    private func backdrop(_ page: Page) -> some View {
        let id: String? = switch page {
        case .cover: model.cover.photoId
        case .photo(let i): model.photos[i].id
        case .summary: nil
        }
        if let id, let image = images[id] {
            GeometryReader { geometry in
                NightPhotoFrame(image: image, size: geometry.size)
            }
            .overlay {
                LinearGradient(stops: [
                    .init(color: DSColor.background.opacity(page == .cover ? 0.55 : 0.35), location: 0),
                    .init(color: .clear, location: page == .cover ? 0.3 : 0.15),
                    .init(color: .clear, location: 0.55),
                    .init(color: DSColor.background.opacity(0.85), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func overlay(_ page: Page) -> some View {
        switch page {
        case .cover: cover
        case .photo(let i): photo(model.photos[i])
        case .summary: summary
        }
    }

    private var cover: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(model.cover.date)
                .dsText(.caption, color: DSColor.textSecondary)
            Text(model.title)
                .dsText(.largeTitle, color: DSColor.textPrimary)
            Text(model.cover.line)
                .dsText(.body, color: DSColor.textSecondary)
            Text("Tap to open")
                .dsText(.footnote, color: DSColor.textTertiary)
                .padding(.top, DSSpacing.m)
        }
        .accessibilityElement(children: .combine)
    }

    private func photo(_ photo: Model.Photo) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if let label = photo.label {
                Text(LocalizedStringKey(label.rawValue))
                    .dsText(.caption, color: DSColor.textPrimary)
            }
            Rectangle()
                .fill(DSColor.separator)
                .frame(height: DSSize.hairline)
            HStack(alignment: .top, spacing: DSSpacing.s) {
                column(Text(photo.bacText) + Text("%").font(.footnote), tint: DSColor.accent) {
                    HStack(spacing: DSSpacing.xxs) {
                        Circle()
                            .fill(IntoxicationStage.stage(for: photo.bac).color)
                            .frame(width: DSSize.dot, height: DSSize.dot)
                        Text(photo.stage)
                    }
                }
                divider
                column(Text("\(photo.drinkNumber)"), tint: DSColor.textPrimary) { Text(photo.drinkName) }
                divider
                column(Text(photo.time), tint: DSColor.textPrimary) { Text(photo.period) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(photo))
    }

    private func column(_ value: Text, tint: Color, @ViewBuilder detail: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            value
                .dsNumber(.largeTitle, weight: .light, color: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            detail()
                .dsText(.footnote, color: DSColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var divider: some View {
        Rectangle()
            .fill(DSColor.separator)
            .frame(width: DSSize.hairline)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.l) {
                    Text(model.title)
                        .dsText(.largeTitle, color: DSColor.textPrimary)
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
                }
            }
        }
    }

    // MARK: Moving

    private func top(current: Int, count: Int) -> some View {
        HStack(spacing: DSSpacing.s) {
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
                case .increment: move(to: current + 1, from: current)
                case .decrement: move(to: current - 1, from: current)
                @unknown default: break
                }
            }
            DSIconButton(systemName: "xmark", label: "Close", size: .small, action: actions.close)
        }
    }

    private func tapZones(current: Int, count: Int) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Button { move(to: current - 1, from: current) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .frame(width: geometry.size.width * 0.35)
                .accessibilityLabel("Previous")
                Button { move(to: current + 1, from: current) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .accessibilityLabel("Next")
            }
            .buttonStyle(.plain)
        }
        .ignoresSafeArea()
    }

    private func move(to target: Int, from current: Int) {
        let pages = pages
        guard pages.indices.contains(target), target != current else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { index = target }
        playHaptic(.storyAdvance(bacDelta: abs(bac(of: pages[target]) - bac(of: pages[current]))))
    }

    private func bac(of page: Page) -> Double {
        if case .photo(let i) = page { return model.photos[i].bac }
        return 0
    }

    /// The page's photo first, then its neighbours; the others are let go.
    private func loadPhotos(around current: Int, in pages: [Page]) async {
        let ids = [current, current + 1, current - 1].filter(pages.indices.contains).compactMap { i -> String? in
            switch pages[i] {
            case .cover: model.cover.photoId
            case .photo(let p): model.photos[p].id
            case .summary: nil
            }
        }
        images = images.filter { ids.contains($0.key) }
        let target = CGSize(width: max(1, size.width * displayScale), height: max(1, size.height * displayScale))
        for id in ids where images[id] == nil || images[id] === openingImage {
            for await image in loadPhoto(id, target) {
                guard !Task.isCancelled else { return }
                images[id] = image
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
