import SwiftUI

/// The guided sign-up's disclaimer step (`OnboardingView`), shown in place rather than in
/// a sheet, so it never dismisses anything itself: the flow moves on in `onAccept`.
struct DisclaimerView: View {
    /// Called with whether Coach stays on.
    let onAccept: (_ coachOn: Bool) -> Void
    @State private var scrolledToBottom = false
    /// Coach is on by default (the owner's call). Its data goes to Anthropic, so the
    /// switch sits here, above "Continue", with what it shares (App Store 5.1.2(i)).
    @State private var coachOn = true

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("Disclaimer")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                    Spacer()
                }
                .padding()

                Divider().background(AppColors.border)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("⚠️ Important Safety Notice")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(AppColors.danger)

                        disclaimerText

                        coachSwitch

                        Color.clear.frame(height: 1)
                            .onAppear { scrolledToBottom = true }
                    }
                    .padding()
                    .foregroundStyle(AppColors.textSecondary)
                    .font(.system(size: 17))
                }

                Divider().background(AppColors.border)

                Button {
                    onAccept(coachOn)
                } label: {
                    Text("I Understand — Continue")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(scrolledToBottom ? AppColors.accent : AppColors.border)
                        .foregroundStyle(scrolledToBottom ? Color.black : AppColors.textTertiary)
                        .cornerRadius(14)
                }
                .disabled(!scrolledToBottom)
                .padding()
            }
        }
    }

    private var disclaimerText: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tracksip is a tool for informational purposes only. BAC (Blood Alcohol Content) estimates are approximations based on the Widmark formula and are NOT a substitute for professional medical advice or law enforcement testing.")
            Text("Do NOT use this app to determine whether you are safe to drive. Impairment can occur at BAC levels below legal limits. Always arrange safe transportation if you have consumed alcohol.")
            Text("Individual BAC is influenced by many factors including food intake, medications, metabolism, and health conditions that this app cannot account for.")
            Text("By continuing, you agree that you use this app at your own risk and that the developers are not liable for any consequences arising from its use.")
        }
    }

    private var coachSwitch: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $coachOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Coach")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AppColors.text)
                    Text("Night reports, weekly coaching and morning plans")
                        .font(.system(size: 14))
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
            .tint(AppColors.accent)
            Text("When Coach is on, your drink logs, BAC estimates, body measurements, night details and how you feel the morning after are sent to Anthropic to write them. You can turn it off at any time in Settings. AI output may be inaccurate and is not medical advice.")
                .font(.system(size: 14))
            Link("Anthropic Privacy Policy", destination: SettingsLinks.anthropicPrivacy)
                .font(.system(size: 14))
                .foregroundStyle(AppColors.accent)
        }
        .padding(14)
        .background(AppColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
