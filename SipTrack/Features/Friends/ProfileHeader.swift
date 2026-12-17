import SwiftUI

/// The top of a person's profile, and of the add-friend sheet: their photo, their name and
/// their @username. With no name, the @username is the title.
struct ProfileHeader: View {
    private let profile: FriendProfile

    init(_ profile: FriendProfile) {
        self.profile = profile
    }

    var body: some View {
        VStack(spacing: DSSpacing.s) {
            DSAvatar(name: profile.name ?? profile.username, colorHex: profile.avatarColor,
                     photoURL: profile.photoURL, size: .profile)
            VStack(spacing: DSSpacing.xxs) {
                if let name = profile.name {
                    Text(name)
                        .dsText(.largeTitle)
                        .foregroundStyle(DSColor.textPrimary)
                    Text(verbatim: "@\(profile.username)")
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                } else {
                    Text(verbatim: "@\(profile.username)")
                        .dsText(.largeTitle)
                        .foregroundStyle(DSColor.textPrimary)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
    }
}
