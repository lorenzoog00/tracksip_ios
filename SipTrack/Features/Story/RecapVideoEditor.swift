import SwiftUI
import UIKit

/// How the video shows one shot, as its editor left it: the small photo in a corner, the two
/// swapped (as a tap swaps them on Social), or the small one left out of this video. The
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

/// A shot in the editor: its two photos apart, or nil when this phone only has them as one
/// (an older shot never posted), which goes in as it was taken.
struct RecapEditShot: Identifiable {
    let id: String
    var parts: (main: UIImage, inset: UIImage)? = nil
    /// Its two photos are still being looked for (from its post, for an older shot).
    var isLoading = true
}

/// Before the recap's video is made: each of its photos a swipe apart, the small one dragged
/// to a corner or tapped to swap the two (as on Social), and a trash under it that takes it
/// out of the video.
struct RecapVideoEditor: View {
    let shots: [RecapEditShot]
    @Binding var edits: [String: RecapShotEdit]
    var loadPhoto: (String, CGSize) -> AsyncStream<UIImage> = NightPhotoStore.thumbnail(for:size:)
    let cancel: () -> Void
    let create: () -> Void
    @State private var page: String?
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(spacing: DSSpacing.m) {
            HStack {
                DSIconButton(systemName: "xmark", label: String(localized: "Cancel"), size: .small, action: cancel)
                Text("Edit your video")
                    .dsText(.headline, color: DSColor.textPrimary)
                    .frame(maxWidth: .infinity)
                Text("\(index + 1) of \(shots.count)")
                    .dsText(.footnote, color: DSColor.textSecondary)
                    .lineLimit(1)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: .zero) {
                    ForEach(shots) { shot in
                        RecapShotPage(shot: shot, edit: binding(shot.id), loadPhoto: loadPhoto)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            tools
            Button("Create video", action: create)
                .buttonStyle(.dsPrimary)
        }
        .padding(DSSpacing.m)
        .background(DSColor.background.ignoresSafeArea())
        .confirmationDialog("Remove the small photo from the video?", isPresented: $confirmsRemoval,
                            titleVisibility: .visible) {
            Button("Remove from video", role: .destructive) {
                if let shot = current { edits[shot.id, default: .init()].keepsInset = false }
            }
        } message: {
            Text("You can't undo this: the video will stay like this, with only the big photo. Your photos aren't deleted.")
        }
    }

    private var index: Int { shots.firstIndex { $0.id == page } ?? 0 }
    private var current: RecapEditShot? { shots.indices.contains(index) ? shots[index] : nil }

    /// Under the photo: the trash while it has a small photo, and what can be done here.
    @ViewBuilder private var tools: some View {
        if current?.isLoading == true {
            ProgressView()
        } else {
            let editable = current?.parts != nil && edits[current?.id ?? ""]?.keepsInset != false
            if editable {
                DSIconButton(systemName: "trash", label: String(localized: "Remove from video")) { confirmsRemoval = true }
            }
            Text(current?.parts == nil ? "This photo goes in as it was taken."
                 : editable ? "Tap the small photo to swap it. Drag it to a corner." : "This photo goes in without its small photo.")
                .dsText(.footnote, color: DSColor.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    private func binding(_ id: String) -> Binding<RecapShotEdit> {
        Binding(get: { edits[id] ?? .init() }, set: { edits[id] = $0 })
    }
}

/// One shot as the video will show it, 3:4, its small photo moved by a drag like a post's.
private struct RecapShotPage: View {
    let shot: RecapEditShot
    @Binding var edit: RecapShotEdit
    let loadPhoto: (String, CGSize) -> AsyncStream<UIImage>
    @GestureState private var drag: CGSize = .zero
    @State private var photo: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let size = Self.fitted(in: geometry.size)
            ZStack(alignment: .topLeading) {
                if let parts = shot.parts {
                    picture(edit.swapped ? parts.inset : parts.main, size: size)
                    if edit.keepsInset { inset(edit.swapped ? parts.main : parts.inset, in: size) }
                } else if let photo {
                    picture(photo, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(DSColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Photo"))
        .task(id: shot.id) {
            guard shot.parts == nil else { return }
            for await loaded in loadPhoto(shot.id, ReelPlan.canvas) { photo = loaded }
        }
    }

    private func picture(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height).clipped()
            .accessibilityHidden(true)
    }

    private func inset(_ image: UIImage, in size: CGSize) -> some View {
        let topLeft = DualCaptureLayout.insetRect(in: size)
        let rect = edit.corner.rect(from: topLeft, in: size).offsetBy(dx: drag.width, dy: drag.height)
        let scale = DualCaptureLayout.scale(for: size)
        let shape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
        return Image(uiImage: image).resizable().scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(shape)
            .overlay(shape.stroke(DSColor.textPrimary,
                                  lineWidth: DualCaptureLayout.borderWidth * scale))
            .contentShape(shape)
            .onTapGesture { withAnimation(reduceMotion ? nil : PostInsetDrag.settle) { edit.swapped.toggle() } }
            // Ahead of the pages' swipe: a drag that starts on the small photo moves it.
            .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .updating($drag) { value, drag, _ in drag = edit.corner.dragOffset(value.translation, from: topLeft, in: size) }
                .onEnded { value in
                    withAnimation(reduceMotion ? nil : PostInsetDrag.settle) {
                        edit.corner = edit.corner.settled(projected: value.predictedEndTranslation, from: topLeft, in: size)
                    }
                })
            .offset(x: rect.minX, y: rect.minY)
            .accessibilityLabel(Text("Small photo \(edit.corner.spokenName)"))
            .accessibilityAction(named: Text("Move small photo")) {
                edit.corner = edit.corner.next
                UIAccessibility.post(notification: .announcement, argument: String(localized: "Small photo \(edit.corner.spokenName)"))
            }
            .accessibilityHint(Text("Swap photos"))
            .accessibilityAddTraits(.isButton)
    }

    /// The largest 3:4 that fits.
    static func fitted(in space: CGSize) -> CGSize {
        let width = min(space.width, space.height * 3 / 4)
        return CGSize(width: width, height: width * 4 / 3)
    }
}
