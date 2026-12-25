import SwiftUI

/// The night camera, BeReal-style: one press takes the back and front cameras together. The
/// back camera fills a 3:4 frame rounded like a post, the front sits top-left as a small
/// inset with a white edge (tap it, or Swap, to make it the big one), and the stamp shows
/// above the shutter exactly as friends will see it. Before the system prompt it says what
/// the camera is for; denied, Settings is the only way back; with no camera, only Close.
struct NightCameraContent: View {
    struct Model {
        enum Stage: Equatable {
            case camera
            /// Before the system prompt, or denied or restricted.
            case permission(denied: Bool)
            /// No camera here, or it couldn't start.
            case unavailable(title: String, detail: String?)
        }

        var stage: Stage
        var stamp: PhotoStamp
        /// Why a shot stays on the phone (`PhotoPosting.privateLine`); nil when it posts.
        var privateLine: String?
        /// The one-time "photos now post" notice, over everything but Close.
        var noticeOwed = false
        var canShoot = true
        var isCapturing: Bool
        /// While a shot is out the shutter waits for it at full strength, not dimmed as if broken.
        var shutterOpacity: Double { canShoot || isCapturing ? 1 : DSOpacity.disabled }
        var hasFront = true
        var isFlashOn = false
        var isFlashAvailable = true
        /// Another app, Split View or the system took the camera for now.
        var isPaused = false
    }

    struct Actions {
        var close: () -> Void = {}
        var toggleFlash: () -> Void = {}
        var swap: () -> Void = {}
        var shoot: () -> Void = {}
        var requestAccess: () -> Void = {}
        var openSettings: () -> Void = {}
        var answerNotice: () -> Void = {}
    }

    let model: Model
    var actions = Actions()
    /// The live cameras in a frame of the size given (`DualCameraPreview`); a picture in a test.
    var preview: (CGSize) -> AnyView = { _ in AnyView(DSColor.surface) }

    var body: some View {
        ZStack {
            DSColor.background.ignoresSafeArea()
            stage
            // Drawn in the camera itself, not presented: a sheet can fail to come up when
            // UIKit hosts the camera (the lock-screen button), and the shutter stays off
            // until "Got it" either way.
            if model.noticeOwed {
                notice
                    .transition(.opacity)
            }
        }
        .animation(DSMotion.fade, value: model.noticeOwed)
        .animation(DSMotion.fade, value: model.stage)
    }

    @ViewBuilder
    private var stage: some View {
        switch model.stage {
        case .camera:
            camera
        case .permission(let denied):
            message(DSEmptyState(systemImage: "camera.fill", title: String(localized: "Photos post to your friends during a night."),
                                 message: denied ? String(localized: "Turn on the camera for TrackSip in Settings.") : nil) {
                Button(denied ? "Open Settings" : "Continue", action: denied ? actions.openSettings : actions.requestAccess)
                    .buttonStyle(.dsPrimary)
            })
        case .unavailable(let title, let detail):
            message(DSEmptyState(systemImage: "camera.fill", title: title, message: detail))
        }
    }

    private var camera: some View {
        CameraColumn {
            topBar(showsFlash: true)
        } photo: { size in
            livePhoto(size: size)
        } stamp: {
            // Friends' photos last a day (`SharedNight.expiresAt`).
            PhotoStampLine(stamp: model.stamp,
                           footnote: model.privateLine ?? String(localized: "Friends see it right after Post · gone in 24 h"))
        } controls: {
            shutterRow
        }
    }

    /// Whom the photo is for, when it posts; one that stays on the phone says so by the stamp.
    private func topBar(showsFlash: Bool) -> some View {
        CameraTopBar(title: model.privateLine == nil ? String(localized: "Photo for your friends") : nil) {
            CameraGlyphButton(systemName: "xmark", label: String(localized: "Close camera"), action: actions.close)
        } trailing: {
            if showsFlash {
                CameraGlyphButton(systemName: model.isFlashOn ? "bolt.fill" : "bolt.slash.fill", label: String(localized: "Flash"),
                                  tint: model.isFlashOn ? DSColor.accent : DSColor.textPrimary,
                                  action: actions.toggleFlash)
                    .disabled(!model.isFlashAvailable)
                    .accessibilityValue(model.isFlashOn ? "On" : "Off")
            }
        }
    }

    private func livePhoto(size: CGSize) -> some View {
        let inset = DualCaptureLayout.insetRect(in: size)
        return ZStack(alignment: .topLeading) {
            preview(size)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.photo, style: .continuous))
                .accessibilityHidden(true)
            if model.hasFront {
                // Tapping the inset swaps the two, and the shot follows: the big one here is
                // the big one in the post.
                Button(action: actions.swap) {
                    Color.clear
                        .frame(width: inset.width, height: inset.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, inset.minX)
                .padding(.top, inset.minY)
                // The Swap button beside the shutter does the same for VoiceOver.
                .accessibilityHidden(true)
            }
            if model.isPaused {
                Text("Camera paused")
                    .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                    .padding(.horizontal, DSSpacing.s)
                    .padding(.vertical, DSSpacing.xs)
                    .background(DSColor.scrim, in: Capsule())
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
        .animation(DSMotion.fade, value: model.isPaused)
        .frame(width: size.width, height: size.height)
    }

    /// The shutter in the middle, in thumb reach; Swap to its right.
    private var shutterRow: some View {
        ZStack {
            Button(action: actions.shoot) {
                ZStack {
                    Circle()
                        .strokeBorder(DSColor.textPrimary, lineWidth: DSSize.shutterRing)
                    Circle()
                        .fill(DSColor.textPrimary)
                        .padding(DSSpacing.xs)
                }
                .frame(width: DSSize.shutter, height: DSSize.shutter)
                .contentShape(Circle())
            }
            .buttonStyle(HubCardPressStyle())
            .disabled(!model.canShoot)
            .opacity(model.shutterOpacity)
            .animation(DSMotion.fade, value: model.canShoot)
            .accessibilityLabel("Take photo")
            if model.hasFront {
                Button(action: actions.swap) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .dsText(.title, weight: .semibold, color: DSColor.textPrimary)
                        .dynamicTypeSize(.large)
                        .frame(width: DSSize.shortcut, height: DSSize.shortcut)
                        .background(DSColor.surfaceRaised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityLabel("Swap cameras")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, DSSpacing.m)
                .transition(.opacity)
            }
        }
        .animation(DSMotion.fade, value: model.hasFront)
    }

    /// Under Close. At the largest text sizes on a small phone it scrolls, so its button can
    /// always be reached.
    private func message(_ content: some View) -> some View {
        VStack(spacing: 0) {
            topBar(showsFlash: false)
            scrollingIfTall(content)
        }
    }

    private func scrollingIfTall(_ content: some View) -> some View {
        ViewThatFits(in: .vertical) {
            content
                .frame(maxHeight: .infinity)
            ScrollView {
                content
                    .padding(.vertical, DSSpacing.l)
            }
        }
    }

    /// Over the whole camera until "Got it", the notice's only answer (owner decision): the
    /// shutter and flash behind it can't be used. Close stays on top of it, so leaving the
    /// camera without agreeing is still one tap; the notice is owed again next time.
    private var notice: some View {
        ZStack {
            DSColor.scrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                // Swallows taps: only "Got it" and Close answer it.
                .onTapGesture {}
                .accessibilityHidden(true)
            // Clear of Close.
            scrollingIfTall(noticeCard)
                .padding(.top, DSSize.cameraBar)
            topBar(showsFlash: false)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var noticeCard: some View {
        VStack(spacing: DSSpacing.l) {
            Text("Your night photos now post to your friends. Incognito nights stay on your phone.")
                .dsText(.headline, color: DSColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Got it", action: actions.answerNotice)
                .buttonStyle(.dsPrimary)
        }
        .padding(DSSpacing.xs)
        .dsCard()
        .frame(maxWidth: DSSize.cameraNotice)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.l)
    }
}

extension NightCameraContent.Model.Stage {
    /// What the camera shows for its permission and how its cameras started.
    init(access: CameraAccess, cameraStatus: DualCameraController.Status) {
        switch access {
        case .authorized where cameraStatus == .unavailable:
            self = .unavailable(title: String(localized: "The camera couldn't start"), detail: String(localized: "Close it and try again."))
        case .authorized: self = .camera
        case .notDetermined: self = .permission(denied: false)
        case .denied: self = .permission(denied: true)
        case .noCamera: self = .unavailable(title: String(localized: "No camera on this device"), detail: nil)
        }
    }
}
