import SwiftUI
import UIKit

/// How the video shows one shot, as the recap left it: the small photo in a corner, the two
/// swapped (as a tap swaps them on Social), or the small one left out of the video. The
/// photos on the phone never change.
nonisolated struct RecapShotEdit: Equatable {
    var corner = PostInsetCorner.topLeading
    var swapped = false
    var keepsInset = true

    /// The photo the video shows for this shot, drawn as the camera draws one.
    func image(main: UIImage, inset: UIImage) -> UIImage {
        let (big, small) = swapped ? (inset, main) : (main, inset)
        return DualCaptureLayout.composite(main: big, inset: keepsInset ? small : nil) { corner.rect(from: $0, in: $1) }
    }
}

/// A shot's small photo on its recap page, where the video will put it: a tap swaps it with
/// the big one, as on Social, and a drag takes it to a corner.
struct RecapShotInset: View {
    let parts: (main: UIImage, inset: UIImage)
    @Binding var edit: RecapShotEdit
    @GestureState private var drag: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let photo = Self.photoRect(parts.main.size, in: geometry.size)
            let topLeft = DualCaptureLayout.insetRect(in: photo.size)
            let rect = edit.corner.rect(from: topLeft, in: photo.size)
                .offsetBy(dx: photo.minX + drag.width, dy: photo.minY + drag.height)
            let scale = DualCaptureLayout.scale(for: photo.size)
            let shape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
            Image(uiImage: edit.swapped ? parts.main : parts.inset).resizable().scaledToFill()
                .frame(width: rect.width, height: rect.height)
                .clipShape(shape)
                .overlay(shape.stroke(DSColor.textPrimary, lineWidth: DualCaptureLayout.borderWidth * scale))
                .contentShape(shape)
                .onTapGesture { withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { edit.swapped.toggle() } }
                // Ahead of the page's taps: a drag that starts on the small photo moves it.
                .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($drag) { value, drag, _ in
                        drag = edit.corner.dragOffset(value.translation, from: topLeft, in: photo.size)
                    }
                    .onEnded { value in
                        withAnimation(reduceMotion ? nil : PostInsetDrag.settle) {
                            edit.corner = edit.corner.settled(projected: value.predictedEndTranslation,
                                                              from: topLeft, in: photo.size)
                        }
                    })
                .position(x: rect.midX, y: rect.midY)
                .accessibilityLabel(Text("Small photo \(edit.corner.spokenName)"))
                .accessibilityHint(Text("Swap photos"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Move small photo")) {
                    edit.corner = edit.corner.next
                    UIAccessibility.post(notification: .announcement,
                                         argument: String(localized: "Small photo \(edit.corner.spokenName)"))
                }
        }
        .ignoresSafeArea()
    }

    /// Where `NightPhotoFrame` draws a photo of `image`'s size on a page of `page`'s size:
    /// filling it when that crops little, else whole and centred.
    static func photoRect(_ image: CGSize, in page: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: page) }
        let across = page.width / image.width, down = page.height / image.height
        let scale = PhotoFraming.fills(imageSize: image, frame: page) ? max(across, down) : min(across, down)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (page.width - size.width) / 2, y: (page.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
