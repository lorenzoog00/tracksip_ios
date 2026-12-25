import SwiftUI

/// What the Coach screen asks for when it is touched. `CoachReportsScreen` answers with the store; a
/// picture of the screen answers with nothing.
struct CoachActions {
    var open: (String) -> Void
    var retry: (String) -> Void
    var delete: (String) -> Void
    var cancel: (String) -> Void
    var newComparison: () -> Void

    static let inert = CoachActions(open: { _ in }, retry: { _ in }, delete: { _ in }, cancel: { _ in },
                                    newComparison: {})
}

/// The Coach screen: a title, the Weekly · Monthly · Comparison control, the newest report
/// of the list in full, and the earlier ones as rows that open on their own page.
struct CoachContent: View {
    let snapshot: CoachSnapshot
    @Binding var tab: CoachTab
    let actions: CoachActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !snapshot.reportsEnabled {
                    enableReports
                }
                DSSegmentedControl(selection: $tab, segments: CoachTab.allCases.map { (value: $0, title: $0.title) })
                    .padding(.bottom, DSSpacing.m)
                let reports = snapshot.reports(for: tab)
                if let latest = reports.first {
                    CoachReportBody(item: latest, actions: actions)
                        .coachReportMenu(latest, actions: actions)
                        .id(latest.id)
                    if reports.count > 1 {
                        earlier(Array(reports.dropFirst()))
                    }
                } else {
                    emptyState
                }
            }
            // A report is written, fails or goes. The tab is not part of it: its list swaps at once.
            .animation(reduceMotion ? DSMotion.fade : DSMotion.travel, value: snapshot)
            .padding(.horizontal, DSSpacing.m)
            .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle("Coach")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if tab == .comparison {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: actions.newComparison) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New comparison")
                }
            }
        }
    }

    private var enableReports: some View {
        NavigationLink(value: Route.enableAIReports) {
            DSListRow(String(localized: "Turn on Coach reports"),
                      subtitle: Text("Enable AI reports in Settings to share your night data with Anthropic."),
                      subtitleLineLimit: nil, accessory: .chevron,
                      leading: { DSIconTile(systemName: "sparkles") })
        }
        .buttonStyle(.dsListRow)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .padding(.bottom, DSSpacing.m)
    }

    private func earlier(_ reports: [CoachReportItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel(String(localized: "Earlier"))
            DSListGroup {
                ForEach(reports) { report in
                    Button {
                        actions.open(report.id)
                    } label: {
                        DSListRow(report.period, subtitle: report.headline.map { Text($0) }, accessory: .chevron)
                    }
                    .buttonStyle(.dsListRow)
                    .coachReportMenu(report, actions: actions)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch tab {
        case .weekly:
            DSEmptyState(systemImage: "calendar", title: String(localized: "No weekly reports"),
                         message: String(localized: "Reports are written after each week with nights out."))
        case .monthly:
            DSEmptyState(systemImage: "calendar", title: String(localized: "No monthly reports"),
                         message: String(localized: "Reports are written on the first day of each new month."))
        case .comparison:
            DSEmptyState(systemImage: "arrow.left.arrow.right", title: String(localized: "No comparisons yet"),
                         message: String(localized: "Pick two nights to see them side by side.")) {
                Button("New comparison", action: actions.newComparison)
                    .buttonStyle(.dsPrimary)
            }
        }
    }
}

/// An earlier report on its own page.
struct CoachReportPage: View {
    let item: CoachReportItem
    let actions: CoachActions

    var body: some View {
        ScrollView {
            CoachReportBody(item: item, actions: actions)
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.xl)
        }
        .background(DSColor.background)
        .navigationTitle(item.period)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One report: a comparison's two nights, the conclusion as a headline and a paragraph,
/// and the other topics under "What stood out".
struct CoachReportBody: View {
    let item: CoachReportItem
    let actions: CoachActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if item.nights.count == 2 {
                DSStatGrid {
                    ForEach(item.nights.indices, id: \.self) { index in
                        let night = item.nights[index]
                        DSStatCell(value: night.peak ?? "—", label: night.title, detail: night.detail,
                                   tone: night.peak == nil ? .neutral : .alcohol)
                            .accessibilityLabel("Night \(index == 0 ? "A" : "B"): \(night.title)")
                    }
                }
                .padding(.bottom, DSSpacing.s)
            }
            conclusion
            if item.status == .ready, !item.sections.isEmpty {
                DSSectionLabel(String(localized: "What stood out"))
                DSListGroup {
                    ForEach(item.sections) { section in
                        topic(section)
                    }
                }
            }
        }
    }

    private var conclusion: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            if item.nights.isEmpty {
                Text(item.period)
                    .dsText(.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            switch item.status {
            case .ready:
                if let headline = item.headline {
                    Text(headline)
                        .dsText(.title)
                        .foregroundStyle(DSColor.textPrimary)
                }
                if let summary = item.summary {
                    Text(summary)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                }
            case .writing:
                HStack(spacing: DSSpacing.s) {
                    ProgressView()
                        .tint(DSColor.textSecondary)
                    Text("Writing your report…")
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .padding(.vertical, DSSpacing.xs)
            case .failed:
                Text("This report could not be written")
                    .dsText(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                Text("The Coach could not be reached. Try again in a moment.")
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
                Button("Try again") {
                    actions.retry(item.id)
                }
                .buttonStyle(.dsPill)
                .padding(.top, DSSpacing.xxs)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func topic(_ section: CoachReportItem.Section) -> some View {
        HStack(alignment: .top, spacing: DSSpacing.s) {
            DSIconTile(systemName: section.icon)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(section.title)
                    .dsText(.body, weight: .semibold)
                    .foregroundStyle(DSColor.textPrimary)
                Text(section.body)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Delete, or Cancel while the report is being written: today's long-press menu.
    func coachReportMenu(_ item: CoachReportItem, actions: CoachActions) -> some View {
        contextMenu {
            if item.canCancel {
                Button(role: .destructive) {
                    actions.cancel(item.id)
                } label: {
                    Label("Cancel", systemImage: "xmark.circle")
                }
            } else {
                Button(role: .destructive) {
                    actions.delete(item.id)
                } label: {
                    Label("Delete Report", systemImage: "trash")
                }
            }
        }
    }
}
