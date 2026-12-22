import SwiftUI
import UIKit

/// Draws the plates of a `ReelPlan`, each once, at the video's size, reading each photo once.
/// Each is compressed as soon as it is drawn (JPEG when opaque, PNG otherwise) and its bitmap
/// let go, so a night of photos stays a few megabytes.
@MainActor
struct ReelPlateRenderer {
    let story: NightStory
    let plan: ReelPlan
    let captions: [String: String]
    /// A photo at full size (`NightPhotoStore.exportImage`), nil when it cannot be read.
    let load: (String) async -> UIImage?

    /// The plan without the photos that cannot be read, and its plates; nil when none can.
    static func make(story: NightStory, captions: [String: String], load: @escaping (String) async -> UIImage?,
                     progress: (Double) -> Void) async throws -> (plan: ReelPlan, plates: [ReelPlan.Plate: Data])? {
        var story = story
        while let plan = ReelPlan(story: story, captions: captions) {
            let drawn = try await ReelPlateRenderer(story: story, plan: plan, captions: captions, load: load).render(progress: progress)
            guard let missing = drawn.missing else { return (plan, drawn.plates) }
            story = NightStory(review: story.review, assets: story.moments.compactMap(\.asset).filter { $0.id != missing },
                               state: NightStoryState())
        }
        return nil
    }

    /// Every plate, or the first photo that could not be read.
    func render(progress: (Double) -> Void) async throws -> (plates: [ReelPlan.Plate: Data], missing: String?) {
        let plates = plan.plates
        var drawn: [ReelPlan.Plate: Data] = [:]
        for id in Set(plates.map(photo(of:))) {
            let image = await id.asyncMap(load)
            if let id, image == nil { return ([:], id) }
            for plate in plates where photo(of: plate) == id {
                try Task.checkCancellation()
                drawn[plate] = draw(plate, image: image)
                progress(Double(drawn.count) / Double(plates.count))
                await Task.yield()
            }
        }
        return (drawn, nil)
    }

    private func photo(of plate: ReelPlan.Plate) -> String? {
        [.peakBackdrop, .end].contains(plate) ? plan.beats[0].assetId : plate.photo
    }

    private func draw(_ plate: ReelPlan.Plate, image: UIImage?) -> Data? {
        let size = ReelPlan.frame(of: plate).size
        let renderer = ImageRenderer(content: content(of: plate, image: image, size: size)
            .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark).dynamicTypeSize(.large))
        renderer.scale = ReelPlan.scale
        renderer.isOpaque = plate.isOpaque
        return plate.isOpaque ? renderer.uiImage?.jpegData(compressionQuality: 0.9) : renderer.uiImage?.pngData()
    }

    @ViewBuilder
    private func content(of plate: ReelPlan.Plate, image: UIImage?, size: CGSize) -> some View {
        switch plate {
        case .photo:
            if let image { ReelPhoto(image: image) }
        case .overlay(let index):
            ReelOverlay(beat: plan.beats[index], event: story.review.event, caption: captions[plan.beats[index].assetId])
        case .peakBackdrop:
            if let image {
                ReelPhoto(image: image).blur(radius: 24, opaque: true).opacity(0.5)
                    .overlay(DSColor.scrim).background(DSColor.background)
            }
        case .peakNumber(let step):
            ReelPeakNumber(value: plan.figure * Double(step + 1) / Double(ReelPlan.numberSteps), figure: plan.figure)
        case .spine:
            let path = story.review.path
            Path(path.cgPath(in: ReelPlan.spineCurve, yMax: path.yMax(ceiling: nil)))
                .stroke(DSColor.accent, style: StrokeStyle(lineWidth: ReelPlan.spineLine, lineCap: .round, lineJoin: .round))
        case .dot:
            Circle().fill(DSColor.textPrimary).padding(DSSpacing.xxs).background(Circle().fill(DSColor.accent.opacity(0.35)))
        case .end:
            ReelEndCard(story: story, image: image)
        }
    }
}

private extension Optional {
    func asyncMap<Mapped>(_ transform: (Wrapped) async -> Mapped?) async -> Mapped? {
        if let self { await transform(self) } else { nil }
    }
}

/// A photo filling its frame, cropped as reels are: a phone's 3:4 photo loses its sides.
struct ReelPhoto: View {
    let image: UIImage?

    var body: some View {
        DSColor.surface.overlay { image.map { Image(uiImage: $0).resizable().scaledToFill() } }.clipped()
    }
}

/// The words over a beat, on gradients that keep them readable over any photo: the hook's
/// date and the night's name, or a photo's time, its stage and its caption.
struct ReelOverlay: View {
    let beat: ReelPlan.Beat
    let event: NightEvent
    let caption: String?

    var body: some View {
        let stage = IntoxicationStage.stage(for: beat.bac), hook = beat.kind == .hook
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(hook ? event.startTime.formatted(.dateTime.weekday(.wide).month(.wide).day().english) : NightReview.time(beat.time))
                .dsText(hook ? .caption : .footnote, weight: .semibold, color: DSColor.textSecondary).monospacedDigit()
            Spacer(minLength: 0)
            if !hook, beat.bac > 0 { Text(stage.name).dsText(.title, color: stage.color) }
            if let statement = hook ? event.displayName : caption, !statement.isEmpty {
                Text(statement).dsPictureFont(size: DSSize.Reel.statement, weight: .heavy).lineLimit(2).minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.l)
        .padding(.top, DSSize.Reel.safeTop)
        .padding(.bottom, DSSize.Reel.safeBottom + ReelPlan.spineFrame.height + DSSpacing.s)
        .background {
            ZStack {
                LinearGradient(stops: [.init(color: DSColor.scrim, location: 0), .init(color: .clear, location: 0.3),
                                       .init(color: .clear, location: 0.4), .init(color: DSColor.scrim, location: 0.8)],
                               startPoint: .top, endPoint: .bottom)
                if !hook, beat.bac > 0 {
                    LinearGradient(colors: [stage.color.opacity(DSOpacity.stageWash), .clear], startPoint: .top, endPoint: .center)
                }
            }
        }
    }
}

/// The night's number counting up to `figure`: amber, rounded, with the stage it ends in.
struct ReelPeakNumber: View {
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

/// The last page of a night's story and of its video: its best photo, its name and numbers,
/// signed with the brand's band.
struct ReelEndCard: View {
    let story: NightStory
    let image: UIImage?

    var body: some View {
        let review = story.review
        VStack(alignment: .leading, spacing: DSSpacing.m) {
            ReelPhoto(image: image)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            Text(review.event.displayName).dsText(.largeTitle).lineLimit(2).minimumScaleFactor(0.7)
            DSStatGrid {
                if review.drinkCount > 0 {
                    DSStatCell(value: "\(review.drinkCount)", label: "Drinks")
                    DSStatCell(value: BACFormat.percent(ReelPlan.figure(of: review)), label: ReelPlan.figureLabel)
                }
                DSStatCell(value: NightFormat.decimal(review.end.timeIntervalSince(review.event.startTime) / 3600), label: "Hours")
                DSStatCell(value: "\(story.moments.count { $0.asset != nil })", label: "Photos")
            }
            Label { Text("Tracksip").dsText(.headline) } icon: {
                Image("LaunchLogo").resizable().renderingMode(.template).scaledToFit().frame(height: DSSize.iconTile)
            }
            .foregroundStyle(DSColor.onBrand)
            .frame(maxWidth: .infinity, minHeight: DSSize.button)
            .background(DSColor.brand, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        }
        .foregroundStyle(DSColor.textPrimary)
        .padding(.horizontal, DSSpacing.l)
        .padding(.top, DSSize.Reel.safeTop)
        .padding(.bottom, DSSize.Reel.safeBottom)
        .background(DSColor.background)
        .dynamicTypeSize(.large)
    }
}
