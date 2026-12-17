import SwiftUI

/// The top of the Nights screen: today's date over the greeting. The screen has no
/// navigation bar, so this is its title.
struct NightsHeader: View {
    private let date: String
    private let greeting: String

    init(date: String, greeting: String) {
        self.date = date
        self.greeting = greeting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Text(greeting)
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.xxs)
    }

    /// "Hey, Lorenzo": the first name, or the username before a name is set, or just "Hey"
    /// before there is a profile.
    nonisolated static func greeting(name: String?, username: String?) -> String {
        let first = name?.split(separator: " ").first.map(String.init)
        guard let who = first ?? username else { return "Hey" }
        return "Hey, \(who)"
    }
}
