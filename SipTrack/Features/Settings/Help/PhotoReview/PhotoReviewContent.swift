import SwiftUI

/// What Review photos draws, from plain values: a spinner until the list comes, then each
/// pending photo with Approve, Reject and Regenerate.
struct PhotoReviewContent: View {
    struct Model: Equatable {
        /// True until the first answer.
        let isLoading: Bool
        let loadError: String?
        let rows: [PhotoReviewRow]
    }

    /// How an item leaves the list, and a photo fades in.
    fileprivate static let change = Animation.easeOut(duration: 0.2)

    let model: Model
    var review: (_ id: String, _ action: PhotoReviewAction) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: DSSpacing.xl) {
            if let loadError = model.loadError {
                PhotoReviewErrorLine(text: loadError)
                    .dsCard()
            }
            if model.isLoading {
                ProgressView()
                    .tint(DSColor.textSecondary)
                    .padding(.top, DSSpacing.xl)
            } else if model.rows.isEmpty && model.loadError == nil {
                DSEmptyState(systemImage: "checkmark.seal", title: String(localized: "Nothing to review"),
                             message: String(localized: "New library photos wait here until you approve or reject them."))
            }
            ForEach(model.rows) { row in
                PhotoReviewItem(row: row) { action in review(row.id, action) }
            }
        }
        .animation(Self.change, value: model.rows.map(\.id))
        .dsScreenColumn(top: DSSpacing.s)
    }
}

/// One pending item: its photo, name and country, and the three actions. It sits on the
/// background, not on a card, so the pills keep their own fill.
private struct PhotoReviewItem: View {
    let row: PhotoReviewRow
    let review: (PhotoReviewAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            PhotoReviewTile(row: row)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(row.item.name)
                    .dsText(.headline, color: DSColor.textPrimary)
                Text(row.detail)
                    .dsText(.footnote, color: DSColor.textSecondary)
            }
            if let error = row.error {
                PhotoReviewErrorLine(text: error)
            }
            // Side by side while the three labels fit, one under the other at large text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DSSpacing.xs) { buttons }
                VStack(spacing: DSSpacing.xs) { buttons }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Every part at its full height: the photo's follows the column's width, and the
        // text and the buttons are never squeezed by what the stack offers.
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var buttons: some View {
        button(.approve, String(localized: "Approve"), systemImage: "checkmark", kind: .primary, isAllowed: row.item.canBeApproved)
        button(.reject, String(localized: "Reject"), systemImage: "xmark", kind: .destructive)
        button(.regenerate, String(localized: "Regenerate"), systemImage: "arrow.clockwise", kind: .neutral)
    }

    private func button(_ action: PhotoReviewAction, _ title: String, systemImage: String,
                        kind: DSPillButtonStyle.Kind, isAllowed: Bool = true) -> some View {
        Button { review(action) } label: {
            HStack(spacing: DSSpacing.xxs) {
                if row.running == action {
                    ProgressView()
                        .controlSize(.small)
                        .tint(kind.foreground)
                } else {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.dsPill(kind))
        .disabled(row.running != nil || !isAllowed)
    }
}

/// The photo at 4:3 over what stands in for it until it loads, with the regeneration in
/// progress or the badge on top. The tile sets the size and the photo is an overlay, so
/// its fill can never widen the column; the clip trims it.
private struct PhotoReviewTile: View {
    private static let aspectRatio: CGFloat = 4 / 3
    let row: PhotoReviewRow

    var body: some View {
        DSColor.surfaceRaised
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .overlay {
                Image(systemName: row.placeholderSymbol)
                    .dsText(.largeTitle, weight: .semibold, color: DSColor.textTertiary)
            }
            .overlay {
                if let url = row.item.photoUrl {
                    AsyncImage(url: url, transaction: Transaction(animation: PhotoReviewContent.change)) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error == nil {
                            ProgressView().tint(DSColor.textSecondary)
                        }
                    }
                }
            }
            .overlay {
                if row.running == .regenerate {
                    VStack(spacing: DSSpacing.xs) {
                        ProgressView().tint(DSColor.textPrimary)
                        Text("Regenerating · up to 2 minutes")
                            .dsText(.footnote, weight: .medium, color: DSColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DSColor.scrim)
                }
            }
            .overlay(alignment: .topLeading) {
                if row.running != .regenerate, let badge = row.badge {
                    Text(badge.text)
                        .dsText(.footnote, weight: .semibold, color: DSColor.textPrimary)
                        .padding(.horizontal, DSSpacing.xs)
                        .padding(.vertical, DSSpacing.xxs)
                        .background(badge.isFailure ? DSColor.danger : DSColor.scrim, in: Capsule())
                        .padding(DSSpacing.s)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
    }
}

/// Why something failed, in red, for the whole list or for one item.
private struct PhotoReviewErrorLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .dsText(.footnote, color: DSColor.danger)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
