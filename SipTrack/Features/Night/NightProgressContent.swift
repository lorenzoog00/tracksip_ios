import SwiftUI

/// What the night in progress does when it is used. The screen fills these in; a picture of
/// the screen leaves them empty.
struct NightProgressActions {
    var openChart: () -> Void
    var remove: (NightProgressSnapshot.Row) -> Void

    static let inert = NightProgressActions(openChart: {}, remove: { _ in })
}

/// Everything the night in progress ("How am I going?") draws, from values, built like the
/// night's Summary: the level now over the night's curve, in one card that opens the full
/// chart; the numbers, the Summary's cells with the peak first; then the timeline.
struct NightProgressContent: View {
    /// Where the sheet scrolls when it opens at the timeline.
    static let timelineAnchor = "timeline"

    private let snapshot: NightProgressSnapshot
    private let actions: NightProgressActions
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(snapshot: NightProgressSnapshot, actions: NightProgressActions) {
        self.snapshot = snapshot
        self.actions = actions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
                .padding(.top, DSSpacing.m)
            DSStatGrid {
                ForEach(snapshot.cells) { cell in
                    DSStatCell(value: cell.value, label: cell.label, tone: cell.tone)
                }
            }
            .padding(.top, DSSpacing.s)
            DSSectionLabel("Timeline")
                .id(Self.timelineAnchor)
            timeline
            Text("Estimates from what you logged, not a breath test.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DSSpacing.xxs)
                .padding(.top, DSSpacing.m)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.bottom, DSSpacing.xl)
    }

    // MARK: The level now

    /// The level now over the curve, in one card. With a curve, the whole card opens the
    /// full chart.
    @ViewBuilder
    private var hero: some View {
        if let curve = snapshot.curve {
            Button(action: actions.openChart) {
                heroCard(curve)
                    .contentShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            }
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(heroAccessibilityLabel(curve))
            .accessibilityHint("Opens the full chart")
            .accessibilityAddTraits(.isButton)
        } else {
            heroCard(nil)
        }
    }

    private func heroCard(_ curve: SummarySnapshot.Curve?) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            DSStatHero(label: "BAC now", value: snapshot.bac, detail: detail)
            if let curve {
                VStack(spacing: DSSpacing.xxs) {
                    DSSparkline(values: curve.values, marks: curve.drinks, from: curve.start, to: curve.end)
                    curveFooter(curve)
                }
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// "● Live · Still rising" while the night is on; the phase alone after it.
    private var detail: Text {
        guard snapshot.canRemove else { return Text(snapshot.phase.line) }
        let live = Text("● Live").fontWeight(.semibold).foregroundStyle(DSColor.success)
        return Text("\(live) · \(snapshot.phase.line)")
    }

    /// When the night started and where the curve ends, under it, with what touching it does.
    private func curveFooter(_ curve: SummarySnapshot.Curve) -> some View {
        HStack(spacing: DSSpacing.xs) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.start))
                    .foregroundStyle(DSColor.textTertiary)
            }
            Spacer(minLength: 0)
            Label("Full chart", systemImage: "arrow.up.left.and.arrow.down.right")
                .foregroundStyle(DSColor.textSecondary)
            Spacer(minLength: 0)
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.end))
                    .foregroundStyle(DSColor.textTertiary)
            }
        }
        .dsText(.footnote)
        .lineLimit(1)
    }

    private func heroAccessibilityLabel(_ curve: SummarySnapshot.Curve) -> String {
        "BAC now \(snapshot.bac), \(snapshot.phase.line). "
            + "Alcohol curve, \(NightReview.time(curve.start)) to \(NightReview.time(curve.end))"
    }

    // MARK: The timeline

    @ViewBuilder
    private var timeline: some View {
        if snapshot.timeline.isEmpty {
            DSEmptyState(systemImage: "wineglass", title: "Nothing logged yet",
                         message: "Drinks and water show here as you log them.")
                .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        } else {
            DSListGroup {
                ForEach(snapshot.timeline) { row in
                    timelineRow(row)
                }
            }
        }
    }

    @ViewBuilder
    private func timelineRow(_ row: NightProgressSnapshot.Row) -> some View {
        let tile = DSIconTile(systemName: row.symbol, tint: row.kind == .water ? DSColor.water : nil)
        if case .drink = row.kind, snapshot.canRemove {
            DSListRow(row.title, subtitle: Text(row.subtitle),
                      leading: { tile },
                      trailing: {
                          HStack(spacing: DSSpacing.xs) {
                              DSListValue(row.value)
                              Menu {
                                  removeButton(row)
                              } label: {
                                  Image(systemName: "ellipsis")
                                      .dsText(.body, weight: .semibold)
                                      .foregroundStyle(DSColor.textSecondary)
                                      .dsTouchTarget(width: DSTextStyle.body.size, height: DSTextStyle.body.size)
                              }
                              .accessibilityLabel("More for \(row.title)")
                          }
                      })
                .contextMenu { removeButton(row) }
        } else {
            DSListRow(row.title, subtitle: Text(row.subtitle),
                      leading: { tile },
                      trailing: { DSListValue(row.value) })
                .accessibilityElement(children: .combine)
        }
    }

    private func removeButton(_ row: NightProgressSnapshot.Row) -> some View {
        Button(role: .destructive) { actions.remove(row) } label: {
            Label("Remove drink", systemImage: "trash")
        }
    }
}
