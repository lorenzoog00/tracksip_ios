import SwiftUI

/// What the camera and its preview say about who sees the shot. Location is never said.
nonisolated enum CameraCopy {
    static let forFriends = "Photo for your friends"
    /// Friends' photos last a day (`SharedNight.expiresAt`).
    static let friendsLine = "Friends see it right after Post · gone in 24 h"

    /// The title at the top: nil when the photo stays on the phone, where the line under the
    /// photo says why instead.
    static func title(privateLine: String?) -> String? {
        privateLine == nil ? forFriends : nil
    }

    /// The line under the photo: who sees it and for how long, or why it stays on the phone
    /// (`PhotoPosting.privateLine`).
    static func footnote(privateLine: String?) -> String {
        privateLine ?? friendsLine
    }
}

/// ✕ on the left and, when the photo goes to friends, "Photo for your friends" in the middle,
/// as Instagram's instant camera. No ✕ while a post is on its way.
struct CameraTopBar: View {
    let title: String?
    let closeLabel: String
    let onClose: (() -> Void)?

    var body: some View {
        ZStack {
            if let title {
                Text(title)
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DSSize.touchTarget + DSSpacing.xs)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack {
                if let onClose {
                    DSIconButton(systemName: "xmark", label: closeLabel, action: onClose)
                }
                Spacer(minLength: .zero)
            }
        }
        .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
        .padding(.horizontal, DSSpacing.m)
    }
}

/// Who sees the photo, under it: "Friends see it right after Post · gone in 24 h", or why it
/// stays on the phone.
struct CameraFootnote: View {
    let privateLine: String?

    var body: some View {
        Text(CameraCopy.footnote(privateLine: privateLine))
            .dsText(.footnote)
            .foregroundStyle(DSColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Flash, the shutter and flip in one row in thumb reach, as Instagram's instant camera: the
/// shutter in the middle whatever the camera offers.
struct CameraShutterRow: View {
    let canShoot: Bool
    let flashOn: Bool
    let flashAvailable: Bool
    let canFlip: Bool
    let onFlash: () -> Void
    let onShutter: () -> Void
    let onFlip: () -> Void

    var body: some View {
        ZStack {
            CameraShutter(enabled: canShoot, action: onShutter)
            HStack {
                DSIconButton(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill", label: "Flash",
                             action: onFlash)
                    .disabled(!flashAvailable)
                    .accessibilityValue(flashOn ? "On" : "Off")
                Spacer(minLength: .zero)
                if canFlip {
                    DSIconButton(systemName: "arrow.triangle.2.circlepath", label: "Swap cameras",
                                 action: onFlip)
                }
            }
            .padding(.horizontal, DSSpacing.xl)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A white disc in a white ring.
struct CameraShutter: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(DSColor.textPrimary, lineWidth: DSSize.shutterRing)
                Circle()
                    .fill(DSColor.textPrimary)
                    .padding(DSSize.shutterRing + DSSpacing.xxs)
            }
            .frame(width: DSSize.shutter, height: DSSize.shutter)
            .contentShape(Circle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel("Take photo")
    }
}
