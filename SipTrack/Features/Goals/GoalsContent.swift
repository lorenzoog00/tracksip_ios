import SwiftUI

/// The Goals screen: the goals that run, then the finished ones, each with its bar. A goal
/// is deleted with a swipe or from its long-press menu. With no goals, an empty state with
/// a few popular ones and a button to make one.
struct GoalsContent: View {
    let active: [GoalRow]
    let history: [GoalRow]
    let suggestions: [GoalSuggestion]
    let onCreate: () -> Void
    let onDelete: (String) -> Void

    var body: some View {
        Group {
            if active.isEmpty && history.isEmpty {
                empty
            } else {
                list
            }
        }
        .background(DSColor.background)
        .navigationTitle("Goals")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: onCreate) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New goal")
            }
        }
    }

    private var list: some View {
        List {
            section("Active", active)
            section("History", history)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(DSSpacing.s)
        .environment(\.defaultMinListRowHeight, DSSize.row)
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [GoalRow]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    GoalRowView(row: row)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(DSColor.surface)
                        .listRowSeparatorTint(DSColor.separator)
                        .contextMenu {
                            Button(role: .destructive) {
                                onDelete(row.id)
                            } label: {
                                Label("Delete Goal", systemImage: "trash")
                            }
                        }
                }
                .onDelete { offsets in
                    offsets.map { rows[$0].id }.forEach(onDelete)
                }
            } header: {
                DSSectionLabel(title)
                    .listRowInsets(EdgeInsets())
            }
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DSEmptyState(systemImage: "trophy", title: "Set your first goal",
                             message: "Track limits that matter to you.")
                DSSectionLabel("Popular goals")
                DSListGroup {
                    ForEach(suggestions) { suggestion in
                        DSListRow(suggestion.title, subtitle: Text(suggestion.detail), subtitleLineLimit: nil,
                                  leading: { DSIconTile(systemName: suggestion.icon) })
                    }
                }
                Button("Create a goal", action: onCreate)
                    .buttonStyle(.dsPrimary)
                    .padding(.top, DSSpacing.l)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.xl)
        }
    }
}

/// One goal: its icon, name and progress, how it stands on the right, and its bar.
struct GoalRowView: View {
    let row: GoalRow

    private var statusColor: Color {
        switch row.tone {
        case .active: DSColor.textSecondary
        case .met: DSColor.success
        case .missed: DSColor.danger
        case .expired: DSColor.textTertiary
        }
    }

    private var barColor: Color {
        if row.isOver { return DSColor.danger }
        switch row.tone {
        case .active: return DSColor.textPrimary
        case .met: return DSColor.success
        case .missed: return DSColor.danger
        case .expired: return DSColor.textTertiary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSListRow(row.title, subtitle: Text(row.detail), titleWeight: .semibold, subtitleLineLimit: nil,
                      leading: { DSIconTile(systemName: row.icon) },
                      trailing: {
                          VStack(alignment: .trailing, spacing: DSSpacing.xxs) {
                              Text(row.status)
                                  .dsText(.footnote, weight: .semibold)
                                  .foregroundStyle(statusColor)
                              if let percent = row.percent {
                                  Text(percent)
                                      .dsText(.footnote)
                                      .monospacedDigit()
                                      .foregroundStyle(DSColor.textSecondary)
                              }
                          }
                          .fixedSize()
                      })
            GoalBar(fraction: row.fraction, color: barColor)
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.s)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar, full at the target.
struct GoalBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        DSColor.surfaceRaised
            .frame(height: DSSize.goalBar)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    color.frame(width: geometry.size.width * fraction)
                }
            }
            .clipShape(Capsule())
            .accessibilityHidden(true)
    }
}
