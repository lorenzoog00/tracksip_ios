import SwiftUI
import Charts
import UIKit


/// A past night's Summary. It reads the night from app state, hands it to `SummaryContent`
/// as a `SummarySnapshot`, and owns what the screen opens: the full chart, the story, the
/// morning plan, the share menu, the saved video and the Delete confirmation.
struct SummaryView: View {
    let eventId: String
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router
    @State private var notes = ""
    @State private var notesSavedAt: Date? = nil
    @State private var showPDFShare = false
    @State private var pdfURL: URL? = nil
    @State private var chartFocus: SummaryChartFocus?
    @State private var destination: SummaryDestination?
    @State private var openedPhoto: OpenedPhoto?
    @State private var story: SummarySnapshot.Story?
    @State private var storyHasMedia = false
    @State private var savedStoryVideo: URL?
    @State private var showingVideo = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var event: NightEvent?      { appState.events.first { $0.id == eventId } }

    var body: some View {
        if let event {
            content(event: event)
        } else {
            Text("Event not found").foregroundStyle(AppColors.textSecondary)
        }
    }

    private func content(event: NightEvent) -> some View {
        let review = appState.nightReview(for: event)
        let snapshot = SummarySnapshot.make(
            event: event, review: review, drinkTypes: appState.allDrinkTypes,
            morning: morningRow(), story: shownStory(event: event, review: review)
        )

        return ScrollView {
            SummaryContent(snapshot: snapshot, notes: $notes, notesSaved: notesSavedAt != nil,
                           actions: actions)
        }
        .background(DSColor.background)
        // The night's name is the page's own title, under the bar.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                shareButton(event: event, review: review, canExport: snapshot.canExportReport)
            }
        }
        .sheet(item: $chartFocus) { focus in
            SummaryChartSheet(data: chartData(event: event, review: review), focus: focus)
        }
        .navigationDestination(item: $destination) { destination in
            destinationView(destination, log: snapshot.log)
        }
        .navigationDestination(item: $openedPhoto) { photo in
            let destination = StoriesView(eventId: eventId,
                                          openingPhoto: StoryOpeningPhoto(asset: photo.asset, image: photo.image))
            if reduceMotion {
                destination
            } else {
                destination.navigationTransition(.zoom(sourceID: photo.asset.id, in: photo.namespace))
            }
        }
        .fullScreenCover(isPresented: $showingVideo) {
            if let savedStoryVideo { StoryMoviePreview(url: savedStoryVideo) }
        }
        .sheet(isPresented: $showPDFShare) {
            if let url = pdfURL {
                ShareSheet(items: [url])
            }
        }
        .onAppear {
            notes = event.notes ?? ""
            refreshStory(for: event)
        }
        .onChange(of: notes) { _, newValue in
            // Filling the field from the saved note is not an edit.
            guard newValue != (self.event?.notes ?? "") else { return }
            appState.updateEventNotes(id: eventId, notes: newValue)
            notesSavedAt = Date()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshStory(for: event) }
        }
    }

    // MARK: What the screen asks for

    private var actions: SummaryActions {
        SummaryActions(
            openChart: { moment in
                if moment != nil { Haptics.shared.play(.selection) }
                chartFocus = SummaryChartFocus(time: moment?.time, relatedTime: moment?.relatedTime)
            },
            open: { destination = $0 },
            openPhoto: { asset, image, namespace in
                openedPhoto = OpenedPhoto(asset: asset, image: image, namespace: namespace)
            },
            checkIn: { router.open(.morningCheckIn(eventId: eventId, preselected: nil)) },
            playVideo: { showingVideo = true },
            delete: { confirmDelete() }
        )
    }

    @ViewBuilder
    private func destinationView(_ destination: SummaryDestination, log: [SummarySnapshot.LogRow]) -> some View {
        switch destination {
        case .story:
            RouteDestinationView(route: .stories(eventId))
        case .enableAIReports:
            RouteDestinationView(route: .enableAIReports)
        case .morningPlan:
            RecoveryPlanView(eventId: eventId)
                .endsAboveAppTabBar()
        case .analysis:
            SummaryAnalysisScreen(eventId: eventId)
                .endsAboveAppTabBar()
        case .log:
            SummaryLogScreen(rows: log)
                .endsAboveAppTabBar()
        }
    }

    /// The morning row, as `NightAnalysisCard` decides it: the old report wins, then the
    /// plan, then the check-in; with AI reports off, the check-in asks to turn them on.
    private func morningRow() -> SummarySnapshot.Morning {
        let aiReportsOn = appState.userProfile.aiReportsEnabled == true
        switch appState.morningSummaryRow(eventId: eventId) {
        case .hidden:
            return .hidden
        case .oldReport:
            return .oldReport
        case .plan:
            guard let record = appState.morningPlans[eventId] else { return .hidden }
            return .plan(headline: record.plan.headline,
                         isRecovery: MorningPlanDisplay.isRecoveryMode(severity: record.severity))
        case .checkIn:
            guard aiReportsOn else { return .enableAI }
            return appState.buildingMorningPlanFor == eventId ? .building : .checkIn
        case .tomorrowMorning:
            return aiReportsOn ? .tomorrow : .enableAI
        }
    }

    /// The story's row shows once the night is over, if it has drinks, photos or a video.
    private func shownStory(event: NightEvent, review: NightReview) -> SummarySnapshot.Story? {
        guard event.endTime != nil, let story else { return nil }
        guard review.drinkCount > 0 || storyHasMedia || story.hasSavedVideo else { return nil }
        return story
    }

    private func refreshStory(for event: NightEvent) {
        guard event.endTime != nil else { return }
        let state = DataStore.shared.loadNightStoryState(eventId: event.id)
        savedStoryVideo = DataStore.shared.savedNightStoryVideo(eventId: event.id)
        let assets = NightPhotoStore.assets(eventId: event.id)
        storyHasMedia = !assets.isEmpty
        let selected = assets.filter { !state.excludedAssetIds.contains($0.id) }
        let previews = selected.count > 3
            ? [selected[0], selected[selected.count / 2], selected[selected.count - 1]]
            : selected
        story = SummarySnapshot.Story(
            photoCount: selected.filter { !$0.isVideo }.count,
            clipCount: selected.filter(\.isVideo).count,
            created: state.generatedAt != nil,
            previews: previews,
            hasSavedVideo: savedStoryVideo != nil
        )
    }

    private func chartData(event: NightEvent, review: NightReview) -> NightBACChartData {
        NightBACChartData(
            eventStart: event.startTime, now: review.end, currentBAC: review.bac(at: review.end),
            samples: review.timeline, entries: review.entries, drinkTypes: appState.allDrinkTypes,
            isFinished: event.endTime != nil
        )
    }

    private func confirmDelete() {
        NoticeCenter.shared.show(Notice(
            icon: "trash.fill",
            tone: .danger,
            title: "Delete this night?",
            message: "Every drink, water and snack logged that night goes with it. This can't be undone.",
            actions: [
                NoticeAction("Delete", kind: .destructive) {
                    appState.deleteEvent(eventId)
                    dismiss()
                },
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }

    // MARK: Share

    /// One tap shares the night's card; with a night report there is also its PDF.
    @ViewBuilder
    private func shareButton(event: NightEvent, review: NightReview, canExport: Bool) -> some View {
        if canExport {
            Menu {
                Button { shareCard(event: event, review: review) } label: {
                    Label("Share Night Card", systemImage: "square.and.arrow.up")
                }
                Button { exportReport(event: event, review: review) } label: {
                    Label("Export Health Report (PDF)", systemImage: "doc.text.fill")
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            Button { shareCard(event: event, review: review) } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func shareCard(event: NightEvent, review: NightReview) {
        let meanBAC = event.endTime.map {
            BACCalculator.meanBACForEvent(
                entries: review.entries, drinkTypes: appState.allDrinkTypes, profile: appState.userProfile,
                eventStart: event.startTime, eventEnd: $0, stomachState: event.stomachState ?? .empty,
                stomachStateTimestamp: event.stomachStateTimestamp, foodEntries: review.foods
            )
        } ?? 0
        let card = SummaryShareCard(
            event: event,
            meanBAC: meanBAC,
            drinkCount: review.drinkCount,
            standardDrinks: review.standardDrinks,
            timeline: review.timeline,
            calories: review.showsCalories ? review.calories : nil,
            waterCount: review.waters.count
        ).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.proposedSize = .init(width: 390, height: 693)
        renderer.scale = 3.0
        guard let image = renderer.uiImage else { return }
        let av = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        // Sharing used to present on the first window's root, so with anything already on
        // screen the button did nothing at all and said nothing about it.
        if let anchor = PresentationAnchor.topMost() {
            av.popoverPresentationController?.sourceView = anchor.view
            anchor.present(av, animated: true)
        }
    }

    private func exportReport(event: NightEvent, review: NightReview) {
        guard let report = event.aiReport else { return }
        let reportData = NightReportData(
            event: event,
            report: appState.shownReport(report),
            drinkCount: review.drinkCount,
            peakBAC: review.peak?.bac ?? 0,
            calories: review.showsCalories ? review.calories : nil,
            waterCount: review.waters.count,
            standardDrinks: review.standardDrinks,
            userProfile: appState.userProfile
        )
        if let url = exportNightReportPDF(reportData) {
            pdfURL = url
            showPDFShare = true
        }
    }
}

/// A photo of the story opened from its thumbnail, with what the zoom starts from.
private struct OpenedPhoto: Hashable {
    let asset: StoryAsset
    let image: UIImage?
    let namespace: Namespace.ID

    static func == (lhs: OpenedPhoto, rhs: OpenedPhoto) -> Bool { lhs.asset.id == rhs.asset.id }
    func hash(into hasher: inout Hasher) { hasher.combine(asset.id) }
}

/// The full chart opened from the Summary: at a key moment, or at the night's end.
struct SummaryChartFocus: Identifiable {
    let id = UUID()
    let time: Date?
    let relatedTime: Date?
}

/// The night's full chart, the same one the night screen shows, with its landscape view.
private struct SummaryChartSheet: View {
    let data: NightBACChartData
    @State private var selection: Date?
    @State private var relatedTime: Date?
    @Environment(\.dismiss) private var dismiss

    init(data: NightBACChartData, focus: SummaryChartFocus) {
        self.data = data
        _selection = State(initialValue: focus.time)
        _relatedTime = State(initialValue: focus.relatedTime)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                NightBACChartCard(
                    data: data,
                    externalSelection: Binding(
                        get: { selection },
                        set: {
                            selection = $0
                            relatedTime = nil
                        }
                    ),
                    relatedTime: relatedTime
                )
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
            }
            .background(DSColor.background)
            .navigationTitle("BAC timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
            }
        }
    }
}

// MARK: - Share Card

private struct SummaryShareCard: View {
    let event: NightEvent
    let meanBAC: Double
    let drinkCount: Int
    let standardDrinks: Double
    let timeline: [BACDataPoint]
    /// nil while calories are turned off.
    let calories: Double?
    let waterCount: Int

    private let cardW: CGFloat = 390
    private let cardH: CGFloat = 693

    private var stage: IntoxicationStage { IntoxicationStage.stage(for: meanBAC) }
    private var peakBAC: Double { timeline.map(\.bac).max() ?? meanBAC }

    private var formattedDate: String {
        let f = AppDates.formatter("MMM d, yyyy")
        return f.string(from: event.startTime)
    }

    private var durationStr: String {
        let d = event.duration
        let h = Int(d / 3600)
        let m = Int(d.truncatingRemainder(dividingBy: 3600) / 60)
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    private var hourlyData: [(label: String, bac: Double)] {
        guard !timeline.isEmpty else { return [] }
        let sorted = timeline.sorted { $0.date < $1.date }
        let start = event.startTime
        let end = event.endTime ?? sorted.last?.date ?? Date()
        let totalHours = max(Int(ceil(end.timeIntervalSince(start) / 3600)), 1)
        let fmt = DateFormatter()
        fmt.dateFormat = "ha"
        return (0...totalHours).map { h in
            let t = start.addingTimeInterval(Double(h) * 3600)
            let bac = BACCalculator.interpolatedBAC(at: t, sorted: sorted)
            return (label: fmt.string(from: t).lowercased(), bac: max(0, bac))
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.04, green: 0.04, blue: 0.07)
                .ignoresSafeArea()

            // Top stage-color sunrise wash
            LinearGradient(
                colors: [stage.color.opacity(0.40), stage.color.opacity(0.08), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 260)

            VStack(spacing: 0) {
                // Branding row
                HStack {
                    HStack(spacing: 8) {
                        if let icon = UIImage(named: "AppIcon") {
                            Image(uiImage: icon)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                                .cornerRadius(5)
                        }
                        Text("TRACKSIP")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(2.5)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Text(formattedDate)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.3))
                }
                .padding(.horizontal, 28)
                .padding(.top, 54)

                Spacer().frame(height: 22)

                // Event name
                Text(event.displayName)
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)

                Text("\(durationStr) night out")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 3)

                Spacer().frame(height: 26)

                // Hero BAC
                ZStack {
                    Ellipse()
                        .fill(RadialGradient(
                            colors: [stage.color.opacity(0.55), .clear],
                            center: .center, startRadius: 0, endRadius: 88
                        ))
                        .frame(width: 210, height: 105)
                        .blur(radius: 28)

                    VStack(spacing: 5) {
                        Text(String(format: "%.3f%%", meanBAC))
                            .font(.system(size: 60, weight: .black, design: .monospaced))
                            .foregroundStyle(stage.color)
                            .shadow(color: stage.color.opacity(0.8), radius: 24, x: 0, y: 0)

                        Text("MEAN BAC  ·  " + stage.name.uppercased())
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(2)
                            .foregroundStyle(stage.color.opacity(0.65))
                    }
                }

                Spacer().frame(height: 28)

                // Hourly BAC chart section
                VStack(alignment: .leading, spacing: 8) {
                    Text("YOUR NIGHT, HOUR BY HOUR")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(1.8)
                        .foregroundStyle(.white.opacity(0.28))
                        .padding(.leading, 2)

                    ShareHourlyChart(data: hourlyData, peakBAC: peakBAC)
                        .frame(height: 144)
                }
                .padding(.horizontal, 28)

                Spacer().frame(height: 22)

                // Stats pill
                HStack(spacing: 0) {
                    ShareMiniStat(emoji: "🍹", value: "\(drinkCount)", label: "drinks")
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 36)
                    if let calories {
                        ShareMiniStat(emoji: "🔥", value: "\(Int(calories))", label: "cal")
                        Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 36)
                    }
                    ShareMiniStat(emoji: "💧", value: "\(waterCount)", label: "water")
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 36)
                    ShareMiniStat(emoji: "🥃", value: String(format: "%.1f", standardDrinks), label: "std")
                }
                .padding(.vertical, 16)
                .background(.white.opacity(0.05))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.1), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 24)

                Spacer()

                Text("tracked with TrackSip")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.15))
                    .padding(.bottom, 46)
            }
        }
        .frame(width: cardW, height: cardH)
    }
}

private struct ShareHourlyChart: View {
    let data: [(label: String, bac: Double)]
    let peakBAC: Double

    private var peakIdx: Int? {
        data.indices.max(by: { data[$0].bac < data[$1].bac })
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let n = max(data.count, 1)
                let gap: CGFloat = 4
                let barW = (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                let yMax = max(peakBAC * 1.15, 0.01)
                let chartH = geo.size.height

                ZStack(alignment: .bottomLeading) {
                    // Grid lines
                    Canvas { ctx, size in
                        for frac in [CGFloat(0.25), 0.50, 0.75] {
                            let y = size.height * (1 - frac)
                            var path = Path()
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(path, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Bars
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(0..<n, id: \.self) { i in
                            let item = data[i]
                            let stg = IntoxicationStage.stage(for: item.bac)
                            let barH = max(CGFloat(item.bac / yMax) * chartH, item.bac > 0 ? 3 : 0)

                            ZStack(alignment: .top) {
                                RoundedRectangle(cornerRadius: min(barW * 0.35, 5))
                                    .fill(LinearGradient(
                                        colors: [stg.color, stg.color.opacity(0.45)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ))
                                    .frame(width: barW, height: barH)

                                if barH > 10 {
                                    RoundedRectangle(cornerRadius: min(barW * 0.35, 5))
                                        .fill(.white.opacity(0.12))
                                        .frame(width: barW, height: min(barH * 0.35, 14))
                                }
                            }
                            .frame(width: barW, height: barH)
                            .overlay(alignment: .top) {
                                if i == peakIdx && item.bac > 0 {
                                    Text(String(format: "%.3f", item.bac))
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(stg.color)
                                        .offset(y: -13)
                                }
                            }
                        }
                    }
                }
            }

            // Hour labels
            HStack(spacing: 4) {
                ForEach(0..<data.count, id: \.self) { i in
                    Text(data[i].label)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.28))
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
        }
    }
}

private struct ShareMiniStat: View {
    let emoji: String
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(emoji)
                .font(.system(size: 18))
            Text(value)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.38))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Drinking Pace helper + card

/// Per-drink sipping duration: min(effectiveDrinkingMinutes, gap to next drink).
struct DrinkSipResult {
    let entry: DrinkEntry
    let drinkType: DrinkType?
    let sipMinutes: Int
}

func drinkSipDurations(entries: [DrinkEntry], drinkTypes: [DrinkType]) -> [DrinkSipResult] {
    let sorted = entries.sorted { $0.timestamp < $1.timestamp }
    return sorted.enumerated().map { i, entry in
        let dt      = drinkTypes.first { $0.id == entry.drinkTypeId }
        let natural = dt?.effectiveDrinkingMinutes ?? 20
        let sipMin: Int
        if i + 1 < sorted.count {
            let gap = Int(sorted[i + 1].timestamp.timeIntervalSince(entry.timestamp) / 60)
            sipMin = gap > 0 ? min(natural, gap) : natural
        } else {
            sipMin = natural
        }
        return DrinkSipResult(entry: entry, drinkType: dt, sipMinutes: sipMin)
    }
}
