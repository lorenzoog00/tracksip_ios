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
                    CameraGlyphButton(systemName: "xmark", label: String(localized: "Discard photo"), action: actions.discard)
                }
            } trailing: { EmptyView() }
        } photo: { size in
            photo(size: size)
        } stamp: {
            // The stamp as it was at the shutter, which is what posts.
            PhotoStampLine(stamp: model.shot.stamp, footnote: model.privateLine, speaks: false)
        } controls: {
            controls
        }
        .background(DSColor.background.ignoresSafeArea())
        .animation(DSMotion.fade, value: model.phase)
    }

    private var buttonTitle: String { model.keepsOnPhone ? String(localized: "Save") : String(localized: "Post") }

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
        case .ready, .posting, .posted, .saved:
            pill
        case .slow:
            closing(String(localized: "Still posting. You can close; it will finish on its own."))
        case .rejected(let reason):
            closing(reason)
        case .done:
            Color.clear
        }
    }

    /// One button from "Post" to "Posted": the shape stays, and its colour and its words
    /// change. Drawn like `.dsPrimary`, but white once sent; not disabled then, which dims.
    private var pill: some View {
        let isReady = model.phase == .ready
        return Button(action: actions.post) {
            ZStack {
                switch model.phase {
                case .posting:
                    HStack(spacing: DSSpacing.xs) {
                        ProgressView()
                            .tint(DSColor.onPrimary)
                        Text("Posting…")
                    }
                case .posted, .saved:
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: "checkmark")
                        Text(model.phase == .posted ? "Posted" : "Saved")
                    }
                default:
                    Text(buttonTitle)
                }
            }
            .dsText(.headline, color: DSColor.onPrimary)
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(maxWidth: .infinity, minHeight: DSSize.button)
            .background(isReady ? DSColor.brand : DSColor.primaryFill,
                        in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        }
        .buttonStyle(DSPlainButtonStyle())
        .opacity(model.phase == .posting ? DSOpacity.pressed : 1)
        .allowsHitTesting(isReady)
        .accessibilityHint(model.keepsOnPhone ? "Saves it to your night" : "Posts it to your friends", isEnabled: isReady)
        .accessibilityRemoveTraits(isReady ? [] : .isButton)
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
