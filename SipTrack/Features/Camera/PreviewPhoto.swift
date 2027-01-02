import SwiftUI
import UIKit

/// The photo just taken, before it posts: tap the small one and the two trade places, pinch
/// either to grow it in its frame and carry it, let go and it settles back. The same moves a
/// post's photo has in the feed (`PostPhoto`), on the same maths (`PhotoZoom`), and, like
/// there, looking is all it is: what posts is the photo as the shutter took it.
struct PreviewPhoto: View {
    let shot: TakenShot
    let size: CGSize
    @Binding var swapped: Bool
    /// Still and plain, for a shot on its way out or turned down.
    var isInteractive = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @State private var zoom = PhotoZoom()
    @State private var pinching = false
    /// The photo is grown: the small one steps aside while it is.
    @State private var grown = false
    @State private var letGo: (from: PhotoZoom, at: Date)?

    private var insetFirst: Bool { swapped && shot.inset != nil }

    var body: some View {
        let inset = DualCaptureLayout.insetRect(in: size)
        let full = CGRect(origin: .zero, size: size)
        ZStack(alignment: .topLeading) {
            photo(shot.main, in: insetFirst ? inset : full, small: insetFirst)
            if let small = shot.inset {
                photo(small, in: swapped ? full : inset, small: !swapped)
                // Over whichever photo the corner holds: the tap that swaps the two.
                Color.clear
                    .frame(width: inset.width, height: inset.height)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: swap)
                    .offset(x: inset.minX, y: inset.minY)
                    .allowsHitTesting(isInteractive && !grown)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.photo, style: .continuous))
        .gesture(pinch)
        .onChange(of: isInteractive) { _, interactive in
            if !interactive { (swapped, grown, pinching, zoom) = (false, false, false, PhotoZoom()) }
        }
    }

    /// Both photos stay in place and trade frames on a swap, so neither redraws from nothing.
    /// Only the big one grows under the fingers.
    private func photo(_ image: UIImage, in frame: CGRect, small: Bool) -> some View {
        let scale = DualCaptureLayout.scale(for: size)
        let shape = RoundedRectangle(cornerRadius: small ? DualCaptureLayout.cornerRadius * scale : 0,
                                     style: .continuous)
        return Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: frame.width, height: frame.height)
            .clipShape(shape)
            // White, like the edge the posted photo has.
            .overlay { small ? shape.strokeBorder(DSColor.textPrimary, lineWidth: DualCaptureLayout.borderWidth * scale) : nil }
            .opacity(small && grown ? 0 : 1)
            .scaleEffect(small ? 1 : zoom.scale, anchor: .topLeading)
            .offset(small ? .zero : zoom.offset)
            .offset(x: frame.minX, y: frame.minY)
            .zIndex(small ? 1 : 0)
    }

    /// The big photo shrinks into the corner while the small one grows to fill the frame.
    private func swap() {
        playHaptic(.selection)
        withAnimation(reduceMotion ? nil : DSMotion.travel) { swapped.toggle() }
    }

    /// Two fingers grow the photo under them and carry it along; it goes back when they leave.
    private var pinch: PhotoPinchGesture {
        PhotoPinchGesture {
            if let letGo { zoom = letGo.from.back(after: Date().timeIntervalSince(letGo.at)) }
            pinching = true
        } onMoved: { factor, from, to in
            guard isInteractive else { return }
            zoom = zoom.moved(by: factor, from: from, to: to, in: size)
            // A pinch inward never makes it bigger, and hides nothing.
            if zoom.scale > 1.01, !grown { fade { grown = true } }
        } onEnded: {
            letGo = reduceMotion ? nil : (zoom, Date())
            pinching = false
            fade { grown = false }
            withAnimation(reduceMotion ? nil : PhotoZoom.back) { zoom = PhotoZoom() }
        }
    }

    private func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: PostWholePhoto.fade), change)
    }
}
