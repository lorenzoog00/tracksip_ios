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
    let snapshot: NightProgressSnapshot
    let actions: NightProgressActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
                .contentTransition(.numericText())
                .padding(.top, DSSpacing.m)
            DSStatGrid {
                ForEach(snapshot.cells) { cell in
                    DSStatCell(value: cell.value, label: cell.label, tone: cell.tone)
                }
            }
            .contentTransition(.numericText())
            .padding(.top, DSSpacing.s)
            DSSectionLabel(String(localized: "Timeline"))
            timeline
            Text("Estimates from what you logged, not a breath test.")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DSSpacing.xxs)
                .padding(.top, DSSpacing.m)
        }
        .animation(reduceMotion ? nil : DSMotion.settle, value: [snapshot.bac] + snapshot.timeline.map(\.id))
        .padding(.horizontal, DSSpacing.m)
        .padding(.bottom, DSSpacing.xl)
    }

    // MARK: The level now

    /// The level now over the curve (`NightCurveCard`), as the Summary draws its peak.
    private var hero: some View {
        NightCurveCard(
            headline: NightCurveCard.Headline(label: String(localized: "BAC now"), value: snapshot.bac, detail: detail,
                                              spoken: String(localized: "BAC now \(snapshot.bac), \(snapshot.phase.line)")),
            curve: snapshot.curve, open: actions.openChart
        )
    }

    /// "● Live · Still rising" while the night is on; the phase alone after it.
    private var detail: Text {
        guard snapshot.canRemove else { return Text(snapshot.phase.line) }
        let live = Text("● Live").fontWeight(.semibold).foregroundStyle(DSColor.success)
        return Text("\(live) · \(snapshot.phase.line)")
    }

    // MARK: The timeline

    @ViewBuilder
    private var timeline: some View {
        if snapshot.timeline.isEmpty {
            DSEmptyState(systemImage: "wineglass", title: String(localized: "Nothing logged yet"),
                         message: String(localized: "Drinks, water and food show here as you log them."))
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
                              value(row)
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
                      trailing: { value(row) })
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func value(_ row: NightProgressSnapshot.Row) -> some View {
        if let value = row.value {
            DSListValue(value)
        }
    }

    private func removeButton(_ row: NightProgressSnapshot.Row) -> some View {
        Button(role: .destructive) { actions.remove(row) } label: {
            Label("Remove drink", systemImage: "trash")
        }
    }
}
