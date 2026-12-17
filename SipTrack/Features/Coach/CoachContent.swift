import SwiftUI

/// What the Coach screen asks for when it is touched. `CoachView` answers with app state; a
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
                    if reports.count > 1 {
                        earlier(Array(reports.dropFirst()))
                    }
                } else {
                    emptyState
                }
            }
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
            DSListRow("Turn on Coach reports",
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
            DSSectionLabel("Earlier")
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
            DSEmptyState(systemImage: "calendar", title: "No weekly reports",
                         message: "Reports are written after each week with nights out.")
        case .monthly:
            DSEmptyState(systemImage: "calendar", title: "No monthly reports",
                         message: "Reports are written on the first day of each new month.")
        case .comparison:
            DSEmptyState(systemImage: "arrow.left.arrow.right", title: "No comparisons yet",
                         message: "Pick two nights to see them side by side.") {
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
                CoachNightPair(nights: item.nights)
                    .padding(.bottom, DSSpacing.s)
            }
            conclusion
            if item.status == .ready, !item.sections.isEmpty {
                DSSectionLabel("What stood out")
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
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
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

/// The two nights of a comparison side by side, each with its peak; one above the other at
/// the largest text sizes.
struct CoachNightPair: View {
    let nights: [CoachReportItem.Night]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: DSSize.hairline))
            : AnyLayout(HStackLayout(spacing: DSSize.hairline))
        layout {
            ForEach(nights.indices, id: \.self) { index in
                cell(nights[index], letter: index == 0 ? "A" : "B")
            }
        }
        .background(DSColor.separator)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private func cell(_ night: CoachReportItem.Night, letter: String) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(night.title)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
            Text(night.peak ?? "—")
                .dsText(.title)
                .monospacedDigit()
                .foregroundStyle(night.peak == nil ? DSColor.textTertiary : DSColor.accent)
            Text(night.detail)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(DSSpacing.m)
        .background(DSColor.surface)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Night \(letter): \(night.title), peak \(night.peak ?? "unknown"), \(night.detail)")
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
