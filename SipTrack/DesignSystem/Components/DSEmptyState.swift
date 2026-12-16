import SwiftUI

/// What a screen or a section shows when it has nothing yet: what is missing, one line on
/// why or what to do, and the button that does it.
///
///     DSEmptyState(systemImage: "person.2", title: "No friends yet",
///                  message: "Invite the people you go out with.") {
///         Button("Invite friends") { … }.buttonStyle(.dsPrimary)
///     }
struct DSEmptyState<Actions: View>: View {
    private let systemImage: String?
    private let title: String
    private let message: String?
    private let actions: Actions

    init(systemImage: String? = nil, title: String, message: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            VStack(spacing: DSSpacing.xs) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .dsText(.largeTitle, weight: .regular)
                        .foregroundStyle(DSColor.textTertiary)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .dsText(.title)
                    .foregroundStyle(DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.l)
        .padding(.vertical, DSSpacing.xl)
    }
}

extension DSEmptyState where Actions == EmptyView {
    init(systemImage: String? = nil, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, title: title, message: message) {
            EmptyView()
        }
    }
}
