import SwiftUI
import UIKit

/// "Your code": my profile's QR code on a white card, with the buttons that share the same
/// link. Whoever points a camera at it opens the link that already adds a friend.
struct YourCodeSheet: View {
    private let profile: FriendProfile
    private let copy: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code: UIImage?
    @State private var copied = false
    @State private var showShare = false

    /// - Parameter copy: Puts the link on the clipboard.
    init(profile: FriendProfile, copy: @escaping (String) -> Void) {
        self.profile = profile
        self.copy = copy
    }

    var body: some View {
        ScrollView {
            YourCodeContent(
                profile: profile, code: code, copied: copied,
                onClose: { dismiss() },
                onShare: { showShare = true },
                onCopy: {
                    copy(YourCodeContent.link(for: profile))
                    // It says so until the sheet closes.
                    copied = true
                }
            )
        }
        .background(DSColor.background)
        .onAppear {
            // Drawn on the phone, once: no network and no server.
            if code == nil {
                code = QRCode.image(for: YourCodeContent.link(for: profile), side: YourCodeContent.codeSide)
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [Invite.message(username: profile.username, spanish: InviteEnvironment.writesSpanish)])
        }
    }
}

/// What the sheet draws, apart from the sheet itself.
struct YourCodeContent: View {
    static let codeSide: CGFloat = 220
    /// How far the avatar stands out over the top of the card.
    private static let avatarOverlap = DSSize.avatarLarge / 2

    private let profile: FriendProfile
    private let code: UIImage?
    private let copied: Bool
    private let onClose: () -> Void
    private let onShare: () -> Void
    private let onCopy: () -> Void

    init(profile: FriendProfile, code: UIImage?, copied: Bool, onClose: @escaping () -> Void,
         onShare: @escaping () -> Void, onCopy: @escaping () -> Void) {
        self.profile = profile
        self.code = code
        self.copied = copied
        self.onClose = onClose
        self.onShare = onShare
        self.onCopy = onCopy
    }

    /// The profile's link: what the code holds, and what "Copy link" copies.
    static func link(for profile: FriendProfile) -> String {
        FriendLink.shareURL(for: profile.username).absoluteString
    }

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            bar
            card
            Text("Point any phone camera at it. It opens your profile.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
            VStack(spacing: DSSpacing.xs) {
                Button("Share my link", action: onShare)
                    .buttonStyle(.dsPrimary)
                Button(copied ? "Link copied" : "Copy link", action: onCopy)
                    .buttonStyle(.dsSecondary)
            }
        }
        .padding(DSSpacing.m)
    }

    private var bar: some View {
        HStack(spacing: DSSpacing.xs) {
            DSIconButton(systemName: "xmark", label: "Close", action: onClose)
            Text("Your code")
                .dsText(.headline)
                .foregroundStyle(DSColor.textPrimary)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Color.clear
                .frame(width: DSSize.iconButton, height: DSSize.iconButton)
        }
    }

    private var card: some View {
        VStack(spacing: DSSpacing.m) {
            VStack(spacing: DSSpacing.xxs) {
                if let name = profile.name {
                    Text(name)
                        .dsText(.title)
                }
                Text(verbatim: "@\(profile.username)")
                    .dsText(.body)
            }
            .foregroundStyle(DSColor.onPrimary)
            .multilineTextAlignment(.center)
            qrCode
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.l)
        .padding(.bottom, DSSpacing.l)
        .padding(.top, Self.avatarOverlap + DSSpacing.s)
        .background(DSColor.primaryFill, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .padding(.top, Self.avatarOverlap)
        .overlay(alignment: .top) {
            DSAvatar(name: profile.name ?? profile.username, colorHex: profile.avatarColor,
                     photoURL: profile.photoURL, size: .large)
                .padding(DSSpacing.xxs)
                .background(DSColor.primaryFill, in: Circle())
        }
    }

    @ViewBuilder
    private var qrCode: some View {
        if let code {
            Image(uiImage: code)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: Self.codeSide, height: Self.codeSide)
                .accessibilityLabel("QR code for your Tracksip profile")
        } else {
            Color.clear
                .frame(width: Self.codeSide, height: Self.codeSide)
        }
    }
}
