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
                    .blur(radius: DSSize.photoBackdropBlur, opaque: true)
                    .overlay(DSColor.photoBackdrop)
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
