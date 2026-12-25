import SwiftUI

/// The first screen while signed out, at every cold start and after a sign-out
/// (`RootScreen.welcome`): Continue with Apple, Continue with Google, Use email, and a
/// small "Not now" that leaves for the tabs' signed-out screens. Signing in moves RootView
/// on by itself, to the guided sign-up or straight to the app.
struct WelcomeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showsEmail = false
    /// The three lines under the name fade in once, as the launch logo steps aside.
    @State private var featuresShown = false
    /// Starts once the launch logo has faded out, slow enough to read the lines as they come.
    private static let featuresFade = Animation.easeOut(duration: 0.5).delay(0.3)

    private static let features: [(icon: String, text: String)] = [
        ("chart.line.uptrend.xyaxis", String(localized: "See your estimated BAC as the night goes on")),
        ("drop.fill", String(localized: "Get water and pace reminders before it's too much")),
        ("person.2.fill", String(localized: "Post photos from your nights for your friends")),
    ]

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    hero
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // The ways in stay at the bottom, in reach of a thumb, whatever the text size.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actions
            }
            // An error makes room for itself above the buttons, and the hero moves with them.
            .animation(reduceMotion ? DSMotion.fade : DSMotion.settle, value: errorMessage)
            .background(DSColor.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showsEmail) {
                AuthView(startOnSignUp: true, showsProviders: false)
            }
        }
        .tint(DSColor.textPrimary)
        .onAppear { withAnimation(Self.featuresFade) { featuresShown = true } }
    }

    private var hero: some View {
        VStack(spacing: DSSpacing.xl) {
            VStack(spacing: DSSpacing.s) {
                Image("LaunchLogo")
                    .accessibilityHidden(true)
                Text("Tracksip")
                    .dsText(.largeTitle)
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Track your nights, pace yourself and share the good moments with friends.")
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                ForEach(Self.features.indices, id: \.self) { index in
                    let feature = Self.features[index]
                    HStack(spacing: DSSpacing.s) {
                        DSIconTile(systemName: feature.icon)
                        Text(feature.text)
                            .dsText(.body)
                            .foregroundStyle(DSColor.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .opacity(featuresShown ? 1 : 0)
            .offset(y: featuresShown || reduceMotion ? 0 : DSSpacing.s)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, DSSpacing.xl)
        .padding(.vertical, DSSpacing.l)
    }

    private var actions: some View {
        VStack(spacing: DSSpacing.xs) {
            if let errorMessage {
                OnboardingFieldNote(errorMessage, color: DSColor.danger)
                    .multilineTextAlignment(.center)
            }
            SignInProviderButtons(isLoading: $isLoading, errorMessage: $errorMessage) {
                session.shouldShowAuth = false
            }

            Button {
                errorMessage = nil
                showsEmail = true
            } label: {
                Label("Use email", systemImage: "envelope.fill")
            }
            .buttonStyle(.dsSecondary)
            .disabled(isLoading)

            OnboardingTextButton(String(localized: "Not now")) {
                session.shouldShowAuth = false
            }
            .disabled(isLoading)

            Text(legal)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DSSpacing.l)
        .padding(.top, DSSpacing.s)
        .padding(.bottom, DSSpacing.xs)
        .background(DSColor.background)
    }

    /// "By continuing, you agree to the Terms of Use and Privacy Policy.", both linked.
    private var legal: AttributedString {
        var terms = AttributedString(String(localized: "Terms of Use"))
        terms.link = SettingsLinks.termsOfUse
        terms.foregroundColor = DSColor.textSecondary
        var privacy = AttributedString(String(localized: "Privacy Policy"))
        privacy.link = SettingsLinks.privacyPolicy
        privacy.foregroundColor = DSColor.textSecondary
        var text = AttributedString(String(localized: "By continuing, you agree to the "))
        text.append(terms)
        text.append(AttributedString(String(localized: " and ")))
        text.append(privacy)
        text.append(AttributedString("."))
        return text
    }
}
