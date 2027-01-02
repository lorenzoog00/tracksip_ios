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

    /// Which photo is big. The viewer's own: what posts is the photo as the shutter took it.
    @State private var swapped = false
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CameraColumn {
            // ✕ only before Post: once sent, the button says how it is going.
            CameraTopBar(title: model.privateLine == nil ? String(localized: "Photo for your friends")
                                                         : String(localized: "Photo just for you")) {
                if model.phase == .ready {
                    CameraGlyphButton(systemName: "xmark", label: String(localized: "Discard photo"), action: actions.discard)
                }
            } trailing: { EmptyView() }
        } photo: { size in
            photo(size: size)
        } stamp: {
            // The stamp as it was at the shutter, which is what posts. The line under it
            // stays the same from Post to Posted, so nothing moves under the thumb.
            let line = String(localized: "Friends see it right after Post · gone in 24 h")
            PhotoStampLine(stamp: model.shot.stamp, footnote: model.privateLine ?? line, speaks: false)
        } controls: {
            controls
        }
        .background(backdrop)
        .animation(DSMotion.fade, value: model.phase)
    }

    /// The screen takes the colour of the photo on it: the shot itself, blurred past
    /// recognition and darkened, so the black around the photo is lit by it instead of dead.
    private var backdrop: some View {
        Image(uiImage: model.shot.main)
            .resizable()
            .scaledToFill()
            .clipped()
            .blur(radius: DSSize.backdropBlur, opaque: true)
            .overlay(DSColor.background.opacity(DSOpacity.scrim))
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    private var buttonTitle: String { model.keepsOnPhone ? String(localized: "Save") : String(localized: "Post") }

    /// Placed like the live preview just before and the post after, with the moves a post's
    /// photo has in the feed: tap the small one and the two trade places, pinch to grow
    /// either in its frame and carry it. Looking is all it is: what posts is the photo as
    /// the shutter took it.
    private func photo(size: CGSize) -> some View {
        DualPhoto(size: size, hasInset: model.shot.inset != nil, swapped: $swapped,
                  whole: .constant(false), corner: .constant(.topLeading), movableInset: false,
                  haptic: { playHaptic(.selection) }) { main, _ in
            Image(uiImage: main ? model.shot.main : model.shot.inset ?? model.shot.main)
                .resizable()
                .scaledToFill()
        }
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.photo, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your photo, \(model.shot.stamp.spokenText)")
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                if model.phase == .ready {
                    Button(buttonTitle, action: actions.post)
                    if model.shot.inset != nil {
                        Button("Swap photos") {
                            PhotoMove.swap($swapped, reduceMotion: reduceMotion) { playHaptic(.selection) }
                        }
                    }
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
            .dsInset()
            .frame(maxWidth: .infinity, minHeight: DSSize.button)
            .background(isReady ? DSColor.brand : DSColor.primaryFill,
                        in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        }
        .buttonStyle(DSPlainButtonStyle())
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
