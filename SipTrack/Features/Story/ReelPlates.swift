import CoreImage
import SwiftUI
import UIKit

/// Draws the plates of a `ReelPlan` at the video's size, each once. A photo's plate is its own
/// file, read once and never drawn here: the encoder fills the frame with it. The others are
/// compressed as soon as they are drawn (JPEG when opaque, PNG otherwise), so a night of photos
/// stays a few megabytes.
@MainActor
struct ReelPlateRenderer {
    let story: NightStory
    let plan: ReelPlan
    let captions: [String: String]
    /// The best photo, behind the figure and the end card.
    let backdrop: UIImage?

    /// The plan made of the photos that can be read, each read once, and its plates; nil when
    /// none can. `load` is a photo's file (`NightPhotoStore.exportData`).
    static func make(story: NightStory, captions: [String: String], load: (String) async -> Data?,
                     progress: (Double) -> Void) async throws -> (plan: ReelPlan, plates: [ReelPlan.Plate: Data])? {
        var story = story, files: [String: Data] = [:], unreadable: Set<String> = []
        while let plan = ReelPlan(story: story, captions: captions) {
            for id in Set(plan.beats.map(\.assetId)) where files[id] == nil && !unreadable.contains(id) {
                if let data = await load(id), CIImage(data: data) != nil { files[id] = data } else { unreadable.insert(id) }
            }
            if !plan.beats.contains(where: { unreadable.contains($0.assetId) }) {
                let renderer = ReelPlateRenderer(story: story, plan: plan, captions: captions,
                                                 backdrop: await image(files[plan.beats[0].assetId]))
                return (plan, try await renderer.render(files: files, progress: progress))
            }
            story = NightStory(review: story.review, assets: story.moments.compactMap(\.asset).filter { !unreadable.contains($0.id) },
                               state: NightStoryState())
        }
        return nil
    }

    /// A photo decoded off the main actor, ready to draw.
    nonisolated static func image(_ data: Data?) async -> UIImage? {
        guard let data else { return nil }
        return await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
    }

    private func render(files: [String: Data], progress: (Double) -> Void) async throws -> [ReelPlan.Plate: Data] {
        let plates = plan.plates
        var drawn: [ReelPlan.Plate: Data] = [:]
        for plate in plates {
            try Task.checkCancellation()
            if let id = plate.photo { drawn[plate] = files[id] } else { drawn[plate] = draw(plate) }
            progress(Double(drawn.count) / Double(plates.count))
            await Task.yield()
        }
        return drawn
    }

    private func draw(_ plate: ReelPlan.Plate) -> Data? {
        let size = ReelPlan.frame(of: plate).size
        let renderer = ImageRenderer(content: content(of: plate)
            .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark).dynamicTypeSize(.large))
        renderer.scale = ReelPlan.scale
        renderer.isOpaque = plate.isOpaque
        return plate.isOpaque ? renderer.uiImage?.jpegData(compressionQuality: 0.9) : renderer.uiImage?.pngData()
    }

    @ViewBuilder
    private func content(of plate: ReelPlan.Plate) -> some View {
        let margins = DSSize.Reel.margins
        switch plate {
        case .photo:
            EmptyView()
        case .overlay(let index):
            ReelOverlay(beat: plan.beats[index], event: story.review.event, caption: captions[plan.beats[index].assetId],
                        insets: EdgeInsets(top: margins.top + ReelPlan.rise, leading: margins.leading,
                                           bottom: margins.bottom, trailing: margins.trailing))
        case .backdrop:
            DSColor.background.overlay {
                backdrop.map { Image(uiImage: $0).resizable().scaledToFill().blur(radius: 24, opaque: true).opacity(0.5) }
            }
            .overlay(DSColor.scrim).clipped()
        case .figureNumber(let step):
            ReelFigureNumber(value: plan.figure * Double(step + 1) / Double(ReelPlan.numberSteps), figure: plan.figure)
        case .spine:
            let path = story.review.path
            Path(path.cgPath(in: ReelPlan.spineCurve, yMax: path.yMax(ceiling: nil))).stroke(DSColor.accent, style: ReelSpine.line)
        case .dot:
            ReelSpine.dot
        case .end:
            ReelEndCard(story: story).padding(margins)
        }
    }
}

/// The words over a beat, on gradients that keep them readable over any photo: the hook's
/// date and the night's name, or a photo's time, the estimate, its stage and its caption.
struct ReelOverlay: View {
    let beat: ReelPlan.Beat
    let event: NightEvent
    let caption: String?
    /// The video's margins (`DSSize.Reel.margins`), or the story page's. The curve goes under
    /// the words: the video's own plate, or on a story page `curve`.
    let insets: EdgeInsets
    var curve: BACPath?

    var body: some View {
        let stage = IntoxicationStage.stage(for: beat.bac), hook = beat.kind == .hook
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(hook ? event.startTime.formatted(.dateTime.weekday(.wide).month(.wide).day().english) : NightReview.time(beat.time))
                .dsText(hook ? .caption : .footnote, weight: .semibold, color: DSColor.textSecondary).monospacedDigit()
            Spacer(minLength: 0)
            if !hook, beat.bac > 0 {
                Text(BACFormat.percent(beat.bac)).dsPictureFont(size: DSSize.Reel.statement, weight: .heavy, design: .rounded)
                    .monospacedDigit().accessibilityLabel("Estimated BAC " + BACFormat.spoken(beat.bac))
                Text(stage.name).dsText(.title, color: stage.color)
            }
            if let statement = hook ? event.displayName : caption, !statement.isEmpty {
                Text(statement).dsPictureFont(size: DSSize.Reel.statement, weight: .heavy).lineLimit(2).minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.bottom, ReelPlan.spineFrame.height + DSSpacing.s)
        .overlay(alignment: .bottom) { curve.map { ReelSpine(path: $0, time: beat.time) } }
        .padding(insets)
        .background {
            ZStack {
                LinearGradient(stops: [.init(color: DSColor.scrim, location: 0), .init(color: .clear, location: 0.3),
                                       .init(color: .clear, location: 0.4), .init(color: DSColor.scrim, location: 0.8)],
                               startPoint: .top, endPoint: .bottom)
                if !hook, beat.bac > 0 {
                    LinearGradient(colors: [stage.color.opacity(DSOpacity.stageWash), .clear], startPoint: .top, endPoint: .center)
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// The night's curve, and on the story's pages a dot at `time`, as the video draws them.
struct ReelSpine: View {
    static let line = StrokeStyle(lineWidth: ReelPlan.spineLine, lineCap: .round, lineJoin: .round)
    static var dot: some View {
        Circle().fill(DSColor.textPrimary).padding(DSSpacing.xxs).background(Circle().fill(DSColor.accent.opacity(0.35)))
    }

    let path: BACPath
    let time: Date

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: geometry.size.width, height: geometry.size.height - ReelPlan.spineLine)
            let yMax = path.yMax(ceiling: nil), bac = BACCalculator.interpolatedBAC(at: time, sorted: path.samples)
            Path(path.cgPath(in: size, yMax: yMax)).stroke(DSColor.accent, style: Self.line)
            Self.dot.frame(width: ReelPlan.dotSize, height: ReelPlan.dotSize).position(path.point(at: time, bac: bac, in: size, yMax: yMax))
        }
        .frame(height: ReelPlan.spineFrame.height)
        .accessibilityHidden(true)
    }
}

/// The night's number counting up to `figure`: amber, rounded, with the stage it ends in.
struct ReelFigureNumber: View {
    let value: Double
    let figure: Double

    var body: some View {
        let stage = IntoxicationStage.stage(for: figure)
        VStack(spacing: DSSpacing.xs) {
            Text(ReelPlan.figureLabel).dsText(.caption, color: DSColor.textSecondary)
            Text(BACFormat.percent(value)).dsPictureFont(size: DSSize.Reel.hero, weight: .heavy, design: .rounded)
                .monospacedDigit().foregroundStyle(DSColor.accent).lineLimit(1).minimumScaleFactor(0.5)
            Text(stage.name).dsText(.title, color: stage.color)
        }
        .padding(.horizontal, DSSpacing.l)
    }
}

/// The night in numbers, signed with the brand's name: the video's last plate, over its
/// blurred best photo, and the story's last page. Its margins are the caller's.
struct ReelEndCard: View {
    let story: NightStory

    var body: some View {
        let review = story.review, photos = story.moments.count { $0.asset != nil }
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            Text(review.event.displayName).dsText(.largeTitle).lineLimit(2).minimumScaleFactor(0.7)
            DSStatGrid {
                if review.drinkCount > 0 {
                    DSStatCell(value: "\(review.drinkCount)", label: "Drinks")
                    DSStatCell(value: BACFormat.percent(review.meanBAC), label: ReelPlan.figureLabel)
                }
                DSStatCell(value: NightFormat.decimal(review.end.timeIntervalSince(review.event.startTime) / 3600), label: "Hours")
                if photos > 0 { DSStatCell(value: "\(photos)", label: "Photos") }
            }
            Label { Text("Tracksip").dsText(.headline) } icon: {
                Image("LaunchLogo").resizable().renderingMode(.template).scaledToFit().frame(height: DSSize.iconTile)
            }
            .foregroundStyle(DSColor.accent)
        }
        .foregroundStyle(DSColor.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}
