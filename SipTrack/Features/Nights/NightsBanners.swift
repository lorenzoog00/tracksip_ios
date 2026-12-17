import SwiftUI

/// A newer version is on the App Store: what it is, the way to it, and a way to stop
/// hearing about this one.
struct NightsUpdateBanner: View {
    private let version: String
    private let storeURL: URL
    private let onDismiss: () -> Void

    init(version: String, storeURL: URL, onDismiss: @escaping () -> Void) {
        self.version = version
        self.storeURL = storeURL
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            HStack(alignment: .top, spacing: DSSpacing.s) {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text("Update available")
                        .dsText(.body, weight: .semibold)
                        .foregroundStyle(DSColor.textPrimary)
                    Text("Tracksip \(version) is available on the App Store.")
                        .dsText(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DSIconButton(systemName: "xmark", label: "Dismiss this update", size: .small,
                             fill: .raised, action: onDismiss)
            }
            Link("Update", destination: storeURL)
                .buttonStyle(.dsPill(.primary))
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}

/// The bar at the foot of Nights when the last sync failed, with the way to try again.
struct NightsSyncBanner: View {
    private let onRetry: () -> Void

    init(onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
    }

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Image(systemName: "exclamationmark.icloud.fill")
                .dsText(.body)
                .foregroundStyle(DSColor.danger)
                .accessibilityHidden(true)
            Text("Sync failed")
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry", action: onRetry)
                .buttonStyle(.dsPill)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .background(DSColor.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(DSColor.separator)
                .frame(height: DSSize.hairline)
        }
    }
}
