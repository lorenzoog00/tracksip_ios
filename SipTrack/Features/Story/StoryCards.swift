import SwiftUI
import UIKit

/// A night photo filling a story-shaped frame without cutting it. A photo close
/// to the frame's shape fills it; any other (a landscape shot, a 3:4 portrait on
/// a tall screen) is shown whole, over a blurred, darkened fill of itself. Filling
/// cropped landscape photos to a narrow strip and blew that strip up past the
/// saved resolution, and cut the top and bottom off portrait photos.
struct NightPhotoFrame: View {
    let image: UIImage
    let size: CGSize

    var body: some View {
        if PhotoFraming.fills(imageSize: image.size, frame: size) {
            filled
        } else {
            ZStack {
                filled
                    .blur(radius: 28, opaque: true)
                    .overlay(Color.black.opacity(0.35))
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private var filled: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

enum PhotoFraming {
    /// Fill (crop) only when that loses at most `maxCropped` of the photo;
    /// otherwise show it whole.
    nonisolated static let maxCropped = 0.12

    nonisolated static func fills(imageSize: CGSize, frame: CGSize) -> Bool {
        guard imageSize.width > 0, imageSize.height > 0, frame.width > 0, frame.height > 0 else { return true }
        let imageRatio = imageSize.width / imageSize.height
        let frameRatio = frame.width / frame.height
        let kept = min(imageRatio, frameRatio) / max(imageRatio, frameRatio)
        return 1 - kept <= maxCropped
    }
}

struct StoryCardView: View {
    let story: NightStory
    let moment: StoryMoment
    let image: UIImage?
    let caption: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if moment.id == "end" {
                    ReelEndCard(story: story, image: image)
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    photoCard(size: geometry.size)
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
        .background(DSColor.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func photoCard(size: CGSize) -> some View {
        let stage = IntoxicationStage.stage(for: moment.bac)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(NightReview.time(moment.timestamp))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .contentTransition(reduceMotion ? .identity : .opacity)
                Spacer()
                Image(systemName: "drop.fill").foregroundStyle(DSColor.accent)
                    .accessibilityLabel("Tracksip")
            }
            Spacer(minLength: 12)
            if !story.review.timeline.isEmpty {
                Text(BACFormat.percent(moment.bac))
                    .dsPictureFont(size: min(size.width * 0.18, StoryLayout.bacMaxSize), weight: .bold, design: .serif)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText(value: moment.bac * 1000))
                    .accessibilityLabel("Estimated BAC " + BACFormat.spoken(moment.bac))
            }
            Text(description(stage: stage))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.82))
                .contentTransition(reduceMotion ? .identity : .opacity)
            if let caption, !caption.isEmpty {
                Text(caption).font(.body).lineLimit(2)
                    .contentTransition(reduceMotion ? .identity : .opacity)
            }
            if !story.review.timeline.isEmpty {
                StorySpineView(path: story.review.path, ceiling: story.review.ceiling, time: moment.timestamp)
                    .frame(height: 36)
                    .padding(.top, StoryLayout.spineGap)
            } else {
                Color.clear.frame(height: 46)
            }
        }
        .padding(.horizontal, DSSpacing.l)
        .padding(.top, StoryLayout.topWithControls)
        .padding(.bottom, StoryLayout.bottomWithControls)
        .frame(width: size.width, height: size.height)
        .background {
            photoBackdrop(color: stage.color)
                .ignoresSafeArea()
        }
    }

    private func photoBackdrop(color: Color) -> some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [color.opacity(0.28), DSColor.background], startPoint: .topTrailing, endPoint: .bottomLeading)
                if let image {
                    NightPhotoFrame(image: image, size: geometry.size)
                        .id(moment.id)
                        .transition(reduceMotion ? .identity : .opacity)
                        .zIndex(1)
                }
                LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.25),
                                       .init(color: .clear, location: 0.43), .init(color: .black.opacity(0.91), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .zIndex(2)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func description(stage: IntoxicationStage) -> String {
        if story.review.timeline.isEmpty {
            return moment.id == "start" ? "Night start" : "No alcohol logged"
        }
        if moment.id == "start", let limit = story.review.ceiling.line {
            return "\(story.review.ceiling.name) \(BACFormat.percent(limit)) · Estimated BAC"
        }
        if moment.id == "peak" { return "Estimated peak during the night" }
        if let limit = story.review.ceiling.line, moment.bac > limit {
            return "Estimated BAC above \(story.review.ceiling.name.lowercased())"
        }
        return "Estimated BAC · \(stage.name)"
    }
}

struct StorySpineView: View {
    let path: BACPath
    let ceiling: StoryCeiling
    let time: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep: SpineSweep?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: sweep == nil || reduceMotion)) { timeline in
            spine(at: reduceMotion ? time : (sweep?.date(at: timeline.date) ?? time))
        }
        .onChange(of: time) { old, new in
            guard !reduceMotion else { return }
            let now = Date.now
            sweep = SpineSweep(from: sweep?.date(at: now) ?? old, to: new, started: now)
        }
        .onChange(of: reduceMotion) { _, enabled in
            if enabled { sweep = nil }
        }
        .task(id: sweep?.started) {
            guard let sweep else { return }
            do { try await SpineSweep.played() } catch { return }
            if self.sweep?.started == sweep.started { self.sweep = nil }
        }
        .accessibilityHidden(true)
    }

    private func spine(at time: Date) -> some View {
        Canvas { context, size in
            var context = context
            let bounds = CGSize(width: max(1, size.width - 8), height: max(1, size.height - 8))
            context.translateBy(x: 4, y: 4)
            let yMax = path.yMax(ceiling: ceiling.line)
            if let limit = ceiling.line {
                let y = path.point(at: path.start, bac: limit, in: bounds, yMax: yMax).y
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: bounds.width, y: y))
                context.stroke(line, with: .color(.white.opacity(ceiling.isPersonal ? 0.55 : 0.27)),
                               style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            let curve = Path(path.cgPath(in: bounds, yMax: yMax))
            let bac = BACCalculator.interpolatedBAC(at: time, sorted: path.samples)
            let dot = path.point(at: time, bac: bac, in: bounds, yMax: yMax)
            context.stroke(curve, with: .color(DSColor.accent.opacity(0.27)), lineWidth: 1)
            var revealed = context
            revealed.clip(to: Path(CGRect(x: -1, y: -2, width: dot.x + 2, height: bounds.height + 4)))
            revealed.stroke(curve, with: .color(DSColor.accent), lineWidth: 1.5)
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 5, y: dot.y - 5, width: 10, height: 10)),
                         with: .color(DSColor.accent.opacity(0.18)))
            context.fill(Path(ellipseIn: CGRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6)), with: .color(.white))
        }
    }
}

/// The fixed layout of a story card. A card is a picture the size of the phone, so its
/// margins and sizes are its own and do not follow the spacing scale.
enum StoryLayout {
    /// Above the card's text: room for the progress rail and the buttons.
    static let topWithControls: CGFloat = 92
    /// Below it: room for the caption button.
    static let bottomWithControls: CGFloat = 60
    static let spineGap: CGFloat = 10
    static let bacMaxSize: CGFloat = 72
}
