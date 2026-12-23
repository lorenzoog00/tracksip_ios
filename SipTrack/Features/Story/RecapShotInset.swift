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
/// the big one, as on Social; a drag lifts it and lets it glide to a corner, and while it is
/// held a trash rises from the bottom, in red, to drop it on (as stories do).
struct RecapShotInset: View {
    let parts: (main: UIImage, inset: UIImage)
    @Binding var edit: RecapShotEdit
    /// Dropped on the trash: asks before taking it out of the video.
    var remove: () -> Void = {}
    /// Set while the photo is held, so the page clears around the trash.
    @Binding var holding: Bool
    @GestureState(reset: PostInsetDrag.reset) private var drag: PostInsetDrag? = nil
    @State private var overTrash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic

    var body: some View {
        GeometryReader { geometry in
            let page = geometry.size
            let photo = Self.photoRect(parts.main.size, in: page)
            let topLeft = DualCaptureLayout.insetRect(in: photo.size)
            let moved = drag?.offset ?? .zero
            let rect = edit.corner.rect(from: topLeft, in: photo.size)
                .offsetBy(dx: photo.minX + moved.width, dy: photo.minY + moved.height)
            let trash = CGPoint(x: page.width / 2, y: page.height - DSSize.button * 2)
            ZStack {
                // The red reaches no higher than the trash.
                if drag != nil { trashZone(at: trash, height: page.height - trash.y).transition(.opacity) }
                small(rect: rect, scale: DualCaptureLayout.scale(for: photo.size))
                    .scaleEffect(drag == nil ? 1 : overTrash ? 0.4 : 1.06)
                    .opacity(overTrash ? 0.6 : 1)
                    .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .updating($drag) { value, drag, _ in
                            if drag == nil { drag = PostInsetDrag(reduceMotion: reduceMotion) }
                            drag?.offset = edit.corner.dragOffset(value.translation, from: topLeft, in: photo.size)
                        }
                        .onChanged { value in
                            let over = hypot(value.location.x - trash.x, value.location.y - trash.y) < DSSize.shortcut
                            if over != overTrash { overTrash = over; if over { playHaptic(.light) } }
                        }
                        .onEnded { value in
                            if overTrash { overTrash = false; remove(); return }
                            let corner = edit.corner.settled(projected: value.predictedEndTranslation,
                                                             from: topLeft, in: photo.size)
                            if corner != edit.corner { playHaptic(.selection) }
                            withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { edit.corner = corner }
                        })
                    .position(x: rect.midX, y: rect.midY)
            }
            .frame(width: page.width, height: page.height)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: drag == nil)
            .animation(reduceMotion ? nil : PostInsetDrag.settle, value: overTrash)
        }
        .ignoresSafeArea()
        .onChange(of: drag == nil) { _, free in holding = !free }
    }

    private func small(rect: CGRect, scale: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
        return Image(uiImage: edit.swapped ? parts.main : parts.inset).resizable().scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay(shape.stroke(DSColor.textPrimary, lineWidth: DualCaptureLayout.borderWidth * scale))
            .contentShape(shape)
            .onTapGesture {
                playHaptic(.selection)
                withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { edit.swapped.toggle() }
            }
            .accessibilityLabel(Text("Small photo \(edit.corner.spokenName)"))
            .accessibilityHint(Text("Swap photos"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: Text("Move small photo")) {
                edit.corner = edit.corner.next
                UIAccessibility.post(notification: .announcement,
                                     argument: String(localized: "Small photo \(edit.corner.spokenName)"))
            }
            .accessibilityAction(named: Text("Remove from video"), remove)
    }

    /// The red that rises from the bottom while the small photo is held, and the trash in it,
    /// which grows and fills with red when the photo is over it.
    private func trashZone(at trash: CGPoint, height: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [.clear, DSColor.danger.opacity(overTrash ? 0.6 : 0.35)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: height)
                .frame(maxHeight: .infinity, alignment: .bottom)
            Image(systemName: "trash")
                .imageScale(.large)
                .foregroundStyle(DSColor.textPrimary)
                .frame(width: DSSize.shortcut, height: DSSize.shortcut)
                .background(Circle().fill(overTrash ? DSColor.danger : DSColor.background.opacity(0.5)))
                .overlay(Circle().stroke(DSColor.textPrimary, lineWidth: DSSize.progressLine))
                .scaleEffect(overTrash ? 1.3 : 1)
                .position(trash)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
