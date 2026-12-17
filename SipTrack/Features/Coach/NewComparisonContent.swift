import SwiftUI

/// The two nights picked for a comparison. The first tap is A, the second B; tapping a
/// picked night lets it go, and a third night replaces A.
struct ComparisonPick: Equatable {
    var a: String?
    var b: String?

    var isComplete: Bool { a != nil && b != nil && a != b }

    mutating func tap(_ id: String) {
        if a == id {
            a = nil
        } else if b == id {
            b = nil
        } else if a == nil {
            a = id
        } else if b == nil {
            b = id
        } else {
            a = id
        }
    }

    /// "A", "B", or nil for a night not picked.
    func letter(for id: String) -> String? {
        if a == id { return "A" }
        if b == id { return "B" }
        return nil
    }
}

/// A past night as the comparison sheet lists it.
struct ComparisonNight: Identifiable, Equatable {
    let id: String
    let title: String
    /// "Sat, Dec 5 · 9:10 PM"
    let subtitle: String

    init(id: String, title: String, subtitle: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }

    init(_ event: NightEvent) {
        self.init(id: event.id, title: event.displayName,
                  subtitle: SummaryFormat.dateLine(start: event.startTime, end: nil))
    }
}

/// "Compare two nights": the two slots at the top, every past night below, newest first,
/// and Compare once two are picked.
struct NewComparisonContent: View {
    let nights: [ComparisonNight]
    @Binding var pick: ComparisonPick
    let onCancel: () -> Void
    let onCompare: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Pick two nights. The first is A, the second B.")
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DSSpacing.xxs)
                    .padding(.bottom, DSSpacing.s)
                slots
                if nights.isEmpty {
                    DSEmptyState(systemImage: "moon.zzz", title: "No past nights",
                                 message: "Nights you have ended show up here.")
                } else {
                    DSSectionLabel("Past nights")
                    DSListGroup {
                        ForEach(nights) { night in
                            Button {
                                pick.tap(night.id)
                            } label: {
                                DSListRow(night.title, subtitle: Text(night.subtitle), trailing: {
                                    badge(pick.letter(for: night.id))
                                })
                            }
                            .buttonStyle(.dsListRow)
                            .accessibilityAddTraits(pick.letter(for: night.id) == nil ? [] : .isSelected)
                        }
                    }
                }
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.l)
        }
        .background(DSColor.background)
        .safeAreaInset(edge: .bottom) {
            Button("Compare", action: onCompare)
                .buttonStyle(.dsPrimary)
                .disabled(!pick.isComplete)
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
                .background(DSColor.background)
        }
        .navigationTitle("Compare two nights")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
    }

    private var slots: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: DSSize.hairline))
            : AnyLayout(HStackLayout(spacing: DSSize.hairline))
        return layout {
            slot("A", id: pick.a)
            slot("B", id: pick.b)
        }
        .background(DSColor.separator)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private func slot(_ letter: String, id: String?) -> some View {
        let night = id.flatMap { id in nights.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text("Night \(letter)")
                .dsText(.caption)
                .foregroundStyle(DSColor.textSecondary)
            Text(night?.title ?? "Not picked")
                .dsText(.headline)
                .foregroundStyle(night == nil ? DSColor.textTertiary : DSColor.textPrimary)
            if let night {
                Text(night.subtitle)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(DSSpacing.m)
        .background(DSColor.surface)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func badge(_ letter: String?) -> some View {
        if let letter {
            Text(letter)
                .dsText(.footnote, weight: .bold)
                .dynamicTypeSize(.large)
                .foregroundStyle(DSColor.onPrimary)
                .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                .background(DSColor.primaryFill, in: Circle())
                .accessibilityLabel("Night \(letter)")
        } else {
            Image(systemName: "plus.circle")
                .dsText(.title, weight: .regular)
                .dynamicTypeSize(.large)
                .foregroundStyle(DSColor.textTertiary)
                .frame(width: DSSize.iconTile, height: DSSize.iconTile)
                .accessibilityHidden(true)
        }
    }
}
