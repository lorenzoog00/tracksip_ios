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

/// A page of a night's story, drawn as its video draws it: a photo under its time, the
/// estimate, its stage and caption and the night's curve, or the night in numbers at the end.
struct StoryCardView: View {
    let story: NightStory
    let moment: StoryMoment
    let image: UIImage?
    let caption: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        page
            .background {
                GeometryReader { geometry in
                    if let image {
                        NightPhotoFrame(image: image, size: geometry.size).id(moment.id).transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .background(DSColor.background)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var page: some View {
        let review = story.review
        if moment.id == "end" {
            ReelEndCard(story: story).padding(StoryLayout.insets)
                .background { if image != nil { DSColor.scrim.ignoresSafeArea() } }
        } else {
            ReelOverlay(beat: ReelPlan.Beat(kind: .photo, assetId: moment.id, time: moment.timestamp, bac: moment.bac, frames: 0),
                        event: review.event, caption: caption, insets: StoryLayout.insets,
                        curve: review.timeline.isEmpty ? nil : review.path)
        }
    }
}

/// The fixed layout of a story page: room for the progress rail and the buttons above its
/// words, and for the caption button below.
enum StoryLayout {
    static let insets = EdgeInsets(top: 92, leading: DSSpacing.l, bottom: 60, trailing: DSSpacing.l)
    /// Where taps move the story: below the rail and buttons, above the caption button.
    static let tapZoneTop: CGFloat = 84, tapZoneBottom: CGFloat = 55
    static let controlIconSize: CGFloat = 16
}
