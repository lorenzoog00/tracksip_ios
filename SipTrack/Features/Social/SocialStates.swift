import SwiftUI

/// Signed out after "Not now" on the welcome: what an account brings here, and the two ways
/// in. Tracking a night needs an account too, so the bar's centre asks the same.
struct SocialSignedOutContent: View {
    var body: some View {
        ScrollView {
            DSEmptyState(systemImage: "person.2", title: String(localized: "Your friends' nights"),
                         message: String(localized: "Create an account to track your nights, post photos from them and see your friends'.")) {
                VStack(spacing: DSSpacing.s) {
                    NavigationLink("Create Account") {
                        AuthView(startOnSignUp: true).endsAboveAppTabBar()
                    }
                    .buttonStyle(.dsPrimary)
                    NavigationLink("Sign In") {
                        AuthView(startOnSignUp: false).endsAboveAppTabBar()
                    }
                    .buttonStyle(.dsSecondary)
                }
            }
            .padding(.top, DSSpacing.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DSColor.background)
    }
}

/// Before the profile has loaded: "Connecting…" over two posts still loading, never a bare
/// spinner or a blank, so the feed looks like itself while it connects. The bar's centre still
/// starts a night or takes a photo offline: tracking needs no social profile.
struct SocialConnectingContent: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                Text("Connecting…")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                PostSkeletonCard()
                PostSkeletonCard()
                    .padding(.top, DSSpacing.l)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
        }
        .scrollDisabled(true)
        .background(DSColor.background)
    }
}

/// The profile listener failed, or nothing came back in time: said plainly, with a way to try
/// again. FriendsStore keeps trying by itself; its first answer replaces this.
struct SocialCouldNotConnectContent: View {
    let onRetry: () -> Void

    var body: some View {
        ScrollView {
            DSEmptyState(systemImage: "wifi.exclamationmark", title: String(localized: "Couldn't connect"),
                         message: String(localized: "Check your connection. We'll keep trying, and you can still track a night meanwhile.")) {
                Button("Try Again", action: onRetry)
                    .buttonStyle(.dsPrimary)
            }
            .padding(.top, DSSpacing.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DSColor.background)
    }
}
