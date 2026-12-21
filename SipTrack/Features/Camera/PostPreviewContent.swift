import SwiftUI

/// The night camera's preview: the photo exactly as it will post (the big photo, the small
/// one in its corner, the stamp), nothing to edit, and one button. "Post" sends it and
/// follows it until it is out; ✕ discards it and goes back to the camera. A photo that stays
/// on the phone says "Save", with the line saying why.
struct PostPreviewContent: View {
    struct Model {
        let shot: TakenShot
        let phase: PostProgress.Phase
        /// "Post", or "Save" for a photo that stays on the phone.
        let keepsOnPhone: Bool
        /// Why it stays on the phone (`PhotoPosting.privateLine`), under the stamp.
        let privateLine: String?
    }

    struct Actions {
        var post: () -> Void = {}
        var discard: () -> Void = {}
        /// Close, once the post is slow or turned down.
        var close: () -> Void = {}
    }

    let model: Model
    var actions = Actions()

    var body: some View {
        CameraColumn {
            // ✕ only before Post: once sent, the button says how it is going.
            CameraTopBar {
                if model.phase == .ready {
                    CameraGlyphButton(systemName: "xmark", label: "Discard photo", action: actions.discard)
                }
            }
        } photo: { size in
            photo(size: size)
        } stamp: {
            // The stamp as it was at the shutter, which is what posts.
            PhotoStampLine(stamp: model.shot.stamp, footnote: model.privateLine, speaks: false)
        } controls: {
            controls
        }
        .background(DSColor.background.ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: model.phase)
    }

    private var buttonTitle: String { model.keepsOnPhone ? "Save" : "Post" }

    /// Placed by `DualCaptureLayout`, like the live preview just before and the post after.
    private func photo(size: CGSize) -> some View {
        let insetRect = DualCaptureLayout.insetRect(in: size)
        let scale = DualCaptureLayout.scale(for: size)
        let insetShape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: model.shot.main)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            if let small = model.shot.inset {
                Image(uiImage: small)
                    .resizable()
                    .scaledToFill()
                    .frame(width: insetRect.width, height: insetRect.height)
                    .clipShape(insetShape)
                    // White, like the edge the posted photo has.
                    .overlay { insetShape.strokeBorder(DSColor.textPrimary, lineWidth: DualCaptureLayout.borderWidth * scale) }
                    .offset(x: insetRect.minX, y: insetRect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.photo, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your photo, \(model.shot.stamp.spokenText)")
        .accessibilityAddTraits(.isImage)
        .accessibilityActions {
            if model.phase == .ready {
                Button(buttonTitle, action: actions.post)
                Button("Discard photo", action: actions.discard)
            }
        }
    }

    /// As tall as the camera's shutter row, so nothing jumps.
    @ViewBuilder
    private var controls: some View {
        switch model.phase {
        case .ready:
            Button(buttonTitle, action: actions.post)
                .buttonStyle(.dsPrimary)
                .accessibilityHint(model.keepsOnPhone ? "Saves it to your night" : "Posts it to your friends")
        case .posting:
            status {
                ProgressView()
                    .tint(DSColor.onPrimary)
                Text("Posting…")
            }
            .opacity(DSOpacity.pressed)
        case .posted:
            status {
                Image(systemName: "checkmark")
                Text("Posted")
            }
        case .saved:
            status {
                Image(systemName: "checkmark")
                Text("Saved")
            }
        case .slow:
            closing("Still posting. You can close; it will finish on its own.")
        case .rejected(let reason):
            closing(reason)
        case .done:
            Color.clear
        }
    }

    /// Where the button was, saying how the post is going.
    private func status(@ViewBuilder _ label: () -> some View) -> some View {
        HStack(spacing: DSSpacing.xs) {
            label()
        }
        .dsText(.headline, color: DSColor.onPrimary)
        .frame(maxWidth: .infinity, minHeight: DSSize.button)
        .background(DSColor.primaryFill, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The reason or the wait, and Close.
    private func closing(_ message: String) -> some View {
        VStack(spacing: DSSpacing.s) {
            Text(message)
                .dsText(.body, color: DSColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close", action: actions.close)
                .buttonStyle(.dsSecondary)
        }
    }
}
