import SwiftUI
import UIKit

/// The preview after the shutter, as the post will look in the feed (Locket's "Send to…",
/// BeReal's send screen): the photo with the small one in its corner and its stamp under it,
/// who sees it, and one button. Nothing to edit. "Post" sends it and follows it until it is
/// out; ✕ discards it. A photo that stays on the phone says "Save", and the line says why.
struct PostPreviewContent: View {
    let main: UIImage
    let inset: UIImage?
    let row: PostStampRow
    let phase: PostProgress.Phase
    /// "Post", or "Save" for a photo that stays on the phone.
    let keepsOnPhone: Bool
    /// Why it stays on the phone (`PhotoPosting.privateLine`).
    let privateLine: String?
    let onPost: () -> Void
    let onDiscard: () -> Void
    let onClose: () -> Void

    @State private var stampHeight: CGFloat = .zero
    @State private var controlsHeight: CGFloat = .zero

    var body: some View {
        VStack(spacing: DSSpacing.s) {
            CameraTopBar(title: CameraCopy.title(privateLine: privateLine), closeLabel: "Discard photo",
                         onClose: phase == .ready ? onDiscard : nil)
            GeometryReader { geometry in
                let room = CGSize(width: geometry.size.width - DSSpacing.m * 2,
                                  height: geometry.size.height - stampHeight)
                card(size: NightCameraView.previewSize(fitting: room))
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
            VStack(spacing: DSSpacing.m) {
                CameraFootnote(privateLine: privateLine)
                bottomBar
            }
            .padding(.horizontal, DSSpacing.l)
            .padding(.bottom, DSSpacing.s)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                controlsHeight = height
            }
        }
        .background(DSColor.background.ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: phase)
        // "Posted · Undo" lands while this is up: above the button, never on it.
        .raisesToasts(by: controlsHeight, releaseAtOnce: true)
    }

    private var buttonTitle: String { keepsOnPhone ? "Save" : "Post" }

    /// The photo and its stamp as one card, the post's own shape.
    private func card(size: CGSize) -> some View {
        VStack(spacing: .zero) {
            photo(size: size)
            PostStamp(row: row)
                .frame(width: size.width)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    stampHeight = height
                }
        }
    }

    /// Placed by `DualCaptureLayout`, like the live camera just before and the post after.
    private func photo(size: CGSize) -> some View {
        let insetRect = DualCaptureLayout.insetRect(in: size)
        let scale = DualCaptureLayout.scale(for: size)
        let insetShape = RoundedRectangle(cornerRadius: DualCaptureLayout.cornerRadius * scale, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: main)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            if let inset {
                Image(uiImage: inset)
                    .resizable()
                    .scaledToFill()
                    .frame(width: insetRect.width, height: insetRect.height)
                    .clipShape(insetShape)
                    .overlay {
                        insetShape.strokeBorder(DSColor.textPrimary, lineWidth: DualCaptureLayout.borderWidth * scale)
                    }
                    .offset(x: insetRect.minX, y: insetRect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(PostStamp.photoShape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your photo")
        .accessibilityAddTraits(.isImage)
        .accessibilityActions {
            if phase == .ready {
                Button(buttonTitle, action: onPost)
                Button("Discard photo", action: onDiscard)
            }
        }
    }

    /// One button that follows the post: Post, Posting…, Posted, or the wait and Close.
    @ViewBuilder
    private var bottomBar: some View {
        Group {
            switch phase {
            case .ready:
                Button(buttonTitle, action: onPost)
                    .buttonStyle(.dsPrimary)
                    .accessibilityHint(keepsOnPhone ? "Saves it to your night" : "Posts it to your friends")
            case .posting:
                status {
                    ProgressView()
                        .tint(DSColor.onPrimary)
                    Text("Posting…")
                }
            case .posted:
                status { Label("Posted", systemImage: "checkmark") }
            case .saved:
                status { Label("Saved", systemImage: "checkmark") }
            case .slow:
                closing("Still posting. You can close; it will finish on its own.")
            case .rejected(let reason):
                closing(reason)
            case .done:
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, minHeight: DSSize.button)
    }

    /// The primary button's look, saying how the post is going: nothing to tap.
    private func status<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Button(action: {}) {
            HStack(spacing: DSSpacing.xs) { content() }
        }
        .buttonStyle(.dsPrimary)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(.isButton)
    }

    /// The reason or the wait, and Close.
    private func closing(_ message: String) -> some View {
        VStack(spacing: DSSpacing.s) {
            Text(message)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close", action: onClose)
                .buttonStyle(.dsSecondary)
        }
    }
}
