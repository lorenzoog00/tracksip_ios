import SwiftUI

/// The check-in card at the top of Home: which night, how it went, and the way in. With AI
/// reports off it links to their setting instead, and the card itself does nothing.
struct MorningCheckInCardContent: View {
    struct Model: Equatable {
        /// `MORNING AFTER · FRIDAY NIGHT`.
        let label: String
        /// `7 drinks · mostly beer · ended 2:40 AM · no water`.
        let recap: String
        let aiReportsEnabled: Bool
    }

    let model: Model
    var checkIn: () -> Void = {}

    var body: some View {
        if model.aiReportsEnabled {
            Button(action: checkIn) {
                card {
                    HStack(spacing: DSSpacing.s) {
                        Text(Symptom.allCases.map(\.emoji).joined(separator: " "))
                            .dsText(.title)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityHidden(true)
                        HStack(spacing: DSSpacing.xxs) {
                            Text("Check in")
                            Image(systemName: "chevron.right")
                        }
                        .dsText(.footnote, weight: .semibold)
                        .foregroundStyle(DSColor.onPrimary)
                        .padding(.horizontal, DSSpacing.s)
                        .frame(minHeight: DSSize.pill)
                        .background(DSColor.primaryFill, in: Capsule())
                    }
                }
            }
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityHint("Opens the morning check-in")
        } else {
            card {
                NavigationLink(value: Route.enableAIReports) {
                    Text(MorningPlanDisplay.enableAILine)
                        .dsText(.footnote, weight: .medium)
                        .foregroundStyle(DSColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(DSPlainButtonStyle())
            }
        }
    }

    private func card<Footer: View>(@ViewBuilder footer: () -> Footer) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(model.label)
                .dsText(.caption)
                .foregroundStyle(DSColor.textSecondary)
            Text(MorningPlanDisplay.checkInTitle)
                .dsText(.title)
                .foregroundStyle(DSColor.textPrimary)
            Text(model.recap)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            footer()
                .padding(.top, DSSpacing.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}

