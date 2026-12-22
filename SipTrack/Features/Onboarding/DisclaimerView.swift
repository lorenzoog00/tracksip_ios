import SwiftUI

/// Step 3, "Before you start": the safety disclaimer, word for word, and the Coach switch.
/// "I understand" stays off until the end has been scrolled into view, as it always has.
/// Shown in place, so it never dismisses anything: the flow moves on in `onAccept`.
struct DisclaimerView: View {
    /// Called with whether Coach stays on.
    let onAccept: (_ coachOn: Bool) -> Void
    @State private var scrolledToBottom = false
    /// Coach is on by default (the owner's call). Its data goes to Anthropic, so the
    /// switch sits here, above the button, with what it shares (App Store 5.1.2(i)).
    @State private var coachOn = true

    /// The legal text, unchanged. Each paragraph gets a short heading of its own.
    private static let notices = [
        DisclaimerNoticeRow(icon: "info.circle.fill", title: String(localized: "An estimate, not a test"),
         text: String(localized: "Tracksip is a tool for informational purposes only. BAC (Blood Alcohol Content) estimates are approximations based on the Widmark formula and are NOT a substitute for professional medical advice or law enforcement testing.")),
        DisclaimerNoticeRow(icon: "car.fill", title: String(localized: "Never use it to decide to drive"),
         text: String(localized: "Do NOT use this app to determine whether you are safe to drive. Impairment can occur at BAC levels below legal limits. Always arrange safe transportation if you have consumed alcohol."), danger: true),
        DisclaimerNoticeRow(icon: "heart.text.square.fill", title: String(localized: "Your body is your own"),
         text: String(localized: "Individual BAC is influenced by many factors including food intake, medications, metabolism, and health conditions that this app cannot account for.")),
        DisclaimerNoticeRow(icon: "hand.raised.fill", title: String(localized: "At your own risk"),
         text: String(localized: "By continuing, you agree that you use this app at your own risk and that the developers are not liable for any consequences arising from its use.")),
    ]

    var body: some View {
        OnboardingStepLayout(String(localized: "Before you start"), message: String(localized: "Tracksip estimates. It does not measure.")) {
            VStack(alignment: .leading, spacing: 0) {
                DSSectionLabel(String(localized: "Important safety notice"))
                DSListGroup {
                    ForEach(Self.notices, id: \.title) { $0 }
                }
                DSSectionLabel(String(localized: "Coach"))
                coach
                Color.clear
                    .frame(height: DSSize.hairline)
                    .onAppear { scrolledToBottom = true }
            }
        } footer: {
            if !scrolledToBottom {
                OnboardingFieldNote(String(localized: "Read to the end to continue."))
            }
            Button("I understand") { onAccept(coachOn) }
                .buttonStyle(.dsPrimary)
                .disabled(!scrolledToBottom)
        }
    }

    private var coach: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            DSListGroup {
                DSListRow(String(localized: "Coach"), subtitle: Text("Night reports, weekly coaching and morning plans"),
                          subtitleLineLimit: nil, trailing: {
                    Toggle("Coach", isOn: $coachOn)
                        .labelsHidden()
                        .tint(DSColor.success)
                })
            }
            OnboardingFieldNote(String(localized: "When Coach is on, your drink logs, BAC estimates, body measurements, night details and how you feel the morning after are sent to Anthropic to write them. You can turn it off at any time in Settings. AI output may be inaccurate and is not medical advice."))
            Link("Anthropic Privacy Policy", destination: SettingsLinks.anthropicPrivacy)
                .dsText(.footnote, weight: .semibold)
                .foregroundStyle(DSColor.textPrimary)
                .underline()
                .frame(minHeight: DSSize.touchTarget)
        }
        .padding(.horizontal, DSSpacing.xxs)
    }
}

/// One paragraph of the disclaimer: an icon, a heading and the text in full.
private struct DisclaimerNoticeRow: View {
    let icon: String
    let title: String
    let text: String
    /// Drawn in red: the line about driving.
    var danger = false

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.s) {
            DSIconTile(systemName: icon, tint: danger ? DSColor.danger : nil)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(title)
                    .dsText(.body, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                Text(text)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityElement(children: .combine)
    }
}
