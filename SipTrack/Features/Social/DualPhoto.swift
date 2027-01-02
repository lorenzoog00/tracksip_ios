import SwiftUI

/// Two photos as the camera takes them: the big one, with the small one inset in a corner.
/// A tap on the inset trades the two over, a drag carries it to the corner it is heading for,
/// a press on the big one hides the inset to see it whole, and two fingers grow the big one in
/// its frame and carry it. A post in the feed (`PostPhoto`) and the photo just taken
/// (`PostPreviewContent`) hand it their own photos, so the moves are the same in both. What
/// the caller may want to keep or say aloud is its own: `swapped`, `whole` and `corner`.
/// The two moves the small photo has, wherever they are asked for: a tap on it or VoiceOver's
/// button swaps, and a press on the big photo or VoiceOver's fades it out.
enum PhotoMove {
    /// The big photo shrinks into the inset while the inset grows to fill the frame.
    static func swap(_ swapped: Binding<Bool>, reduceMotion: Bool, haptic: () -> Void) {
        haptic()
        withAnimation(reduceMotion ? nil : DSMotion.travel) { swapped.wrappedValue.toggle() }
    }

    /// The small photo fades out or back in.
    static func fade(_ change: () -> Void) {
        withAnimation(.easeOut(duration: PostWholePhoto.fade), change)
    }
}

struct DualPhoto<Photo: View>: View {
    let size: CGSize
    /// There is a second photo. Without one the big photo is alone and only the pinch works.
    let hasInset: Bool
    @Binding var swapped: Bool
    /// The big photo on its own, because VoiceOver asked for it.
    @Binding var whole: Bool
    /// Where the inset sits: the drag writes the corner it settles in.
    @Binding var corner: PostInsetCorner
    /// The inset can be carried to another corner.
    var movableInset = true
    /// Two fingers are on the photo (true), or left it (false).
    var onZoom: (Bool) -> Void = { _ in }
    /// Played when the two trade places or the inset changes corner.
    var haptic: () -> Void = {}
    /// One of the two photos, to fill the frame it is handed: `main` says which of them it
    /// is, `small` whether it is the one in the corner now.
    @ViewBuilder let photo: (_ main: Bool, _ small: Bool) -> Photo

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// The big photo is held: the small one fades out once the press has lasted.
    @State private var holding = false
    @GestureState(reset: PostInsetDrag.reset) private var drag: PostInsetDrag? = nil
    /// The lift that ends a drag of the inset, or a pinch, isn't a tap.
    @State private var dragEndedAt: Date?
    /// A pinch ran during this drag of the inset: its finger isn't moving the photo.
    @State private var dragSawPinch = false
    @State private var pinchHides = false
    @State private var zoom = PhotoZoom()
    @State private var pinching = false
    @State private var letGo: (from: PhotoZoom, at: Date)?

    private var insetHidden: Bool {
        PostWholePhoto.hidesInset(hasInset: hasInset, held: holding, voiceOver: whole, pinching: pinchHides)
    }

    /// Both photos stay where they are and trade frames on a swap, so neither redraws from
    /// nothing. Placed by `DualCaptureLayout`, like the camera, or mirrored into another corner.
    var body: some View {
        let full = CGRect(origin: .zero, size: size)
        let topLeft = DualCaptureLayout.insetRect(in: size)
        let moved = drag?.offset ?? .zero
        let inset = corner.rect(from: topLeft, in: size).offsetBy(dx: moved.width, dy: moved.height)
        let scale = DualCaptureLayout.scale(for: size)
        let mainIsSmall = hasInset && swapped
        ZStack(alignment: .topLeading) {
            layer(main: true, in: mainIsSmall ? inset : full, small: mainIsSmall, scale: scale)
            if hasInset {
                layer(main: false, in: swapped ? full : inset, small: !swapped, scale: scale)
                // Over the inset, whichever photo it holds: a tap swaps, a drag moves it. A
                // drag that starts here moves the photo, not the feed or the night's pages.
                Color.clear
                    .frame(width: inset.width, height: inset.height)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: tapInset)
                    .gesture(dragGesture(from: topLeft), isEnabled: movableInset)
                    .allowsHitTesting(!insetHidden)
                    .offset(x: inset.minX, y: inset.minY)
                    .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .gesture(pinchGesture)
        // Notification Center, a call or the app leaving takes the touch.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { (holding, dragSawPinch) = (false, false) }
        }
        .onDisappear {
            holding = false
            if pinching { onZoom(false) }
            (pinching, pinchHides, dragSawPinch, zoom) = (false, false, false, PhotoZoom())
        }
    }

    /// One of the two photos in its frame. Pressing the big one holds it; any lift lets go.
    private func layer(main: Bool, in rect: CGRect, small: Bool, scale: CGFloat) -> some View {
        // The big one is left square: whoever shows it cuts it to their own shape.
        let shape = RoundedRectangle(cornerRadius: small ? DualCaptureLayout.cornerRadius * scale : 0,
                                     style: .continuous)
        return photo(main, small)
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DSColor.textPrimary, lineWidth: small ? DualCaptureLayout.borderWidth * scale : 0) }
            .contentShape(shape)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 10, perform: {},
                                onPressingChanged: { pressing in
                if !small || !pressing { press(pressing) }
            })
            .opacity(small && insetHidden ? 0 : 1)
            .scaleEffect(small ? 1 : zoom.scale, anchor: .topLeading)
            .offset(x: rect.minX, y: rect.minY)
            .offset(small ? .zero : zoom.offset)
            .zIndex(small ? 1 : 0)
    }

    // MARK: - Gestures

    /// Two fingers grow the photo under them and carry it along; it goes back when they leave.
    private var pinchGesture: PhotoPinchGesture {
        PhotoPinchGesture {
            if let letGo { zoom = letGo.from.back(after: Date().timeIntervalSince(letGo.at)) }
            pinching = true
            onZoom(true)
        } onMoved: { factor, from, to in
            zoom = zoom.moved(by: factor, from: from, to: to, in: size)
            // A pinch inward never makes it bigger, and hides nothing.
            if zoom.scale > 1.01, !pinchHides { PhotoMove.fade { pinchHides = true } }
        } onEnded: {
            guard pinching else { return }
            letGo = reduceMotion ? nil : (zoom, Date())
            dragEndedAt = Date()
            pinching = false
            PhotoMove.fade { pinchHides = false }
            withAnimation(reduceMotion ? nil : PhotoZoom.back) { zoom = PhotoZoom() }
            onZoom(false)
        }
    }

    /// The finger down on the big photo: the small one fades out once the press has lasted
    /// `PostWholePhoto.minimumPress` (the fade waits that long, so a tap that lifts sooner
    /// never shows it), and comes back at the lift.
    private func press(_ pressing: Bool) {
        guard pressing, hasInset else {
            if holding { PhotoMove.fade { holding = false } }
            return
        }
        withAnimation(.easeOut(duration: PostWholePhoto.fade).delay(PostWholePhoto.minimumPressSeconds)) {
            holding = true
        }
    }

    /// A tap on the inset swaps; the lift that ends a drag of it, or a pinch, doesn't.
    private func tapInset() {
        if pinching || dragEndedAt.map({ Date().timeIntervalSince($0) < 0.5 }) == true { return }
        PhotoMove.swap($swapped, reduceMotion: reduceMotion, haptic: haptic)
    }

    /// The inset follows the finger anywhere on the big photo and settles in the corner it is
    /// heading for. Measured on the screen, since the inset moves under the finger.
    private func dragGesture(from topLeft: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                if drag == nil { drag = PostInsetDrag(reduceMotion: reduceMotion) }
                // A pinch that began with a finger on the inset grows the photo; the inset stays.
                guard !pinching else { return }
                drag?.offset = corner.dragOffset(value.translation, from: topLeft, in: size)
            }
            .onChanged { _ in
                if pinching, !dragSawPinch { dragSawPinch = true }
            }
            .onEnded { value in
                dragEndedAt = Date()
                defer { dragSawPinch = false }
                guard !dragSawPinch, !pinching else { return }
                settle(in: corner.settled(projected: value.predictedEndTranslation, from: topLeft, in: size))
            }
    }

    /// The inset into `corner`, with a light tick when it changes corner.
    private func settle(in corner: PostInsetCorner) {
        if corner != self.corner { haptic() }
        withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { self.corner = corner }
    }

}
