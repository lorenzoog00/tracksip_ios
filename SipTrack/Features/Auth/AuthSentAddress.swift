import SwiftUI

// Mobbin: N26's verify email shows the address the link went to under the title
// (https://mobbin.com/screens/2fd5d43d-fdf4-4c46-865c-551742ac7fe5).

/// Where an email went: the line that says so and the address, in a box like the field it
/// was typed in. On "Check your email" and on the reset password's "Check your inbox".
struct AuthSentAddress: View {
    let label: String
    let address: String

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(label)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Text(address)
                .dsText(.headline)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onboardingField()
        .accessibilityElement(children: .combine)
    }
}
