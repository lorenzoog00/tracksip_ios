import SwiftUI
import UIKit

/// A past night's Summary. It reads the night from `NightStore`, hands it to
/// `SummaryContent` as a `SummarySnapshot`, and owns what the screen opens: the full chart,
/// the story, the morning plan, the share sheet, the saved video and the Delete confirmation.
struct SummaryScreen: View {
    let eventId: String
    @Environment(NightStore.self) private var nights
    @Environment(NightActions.self) private var nightActions
    @Environment(NightStoryStore.self) private var stories
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(ProfileStore.self) private var profile
    @Environment(ReportsStore.self) private var reports
    @Environment(SettingsEnvironment.self) private var settings
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    @State private var notes = ""
    @State private var notesSavedAt: Date? = nil
    @State private var sharing: SharedItem?
    @State private var chartFocus: SummaryChartFocus?
    @State private var destination: SummaryDestination?
    @State private var openedPhoto: OpenedPhoto?
    @State private var story: SummarySnapshot.Story?
    @State private var storyHasMedia = false
    @State private var showingVideo = false

    private var event: NightEvent? { nights.events.first { $0.id == eventId } }

    var body: some View {
        if let event {
            content(event: event)
        } else {
            Text("Event not found").dsText(.body, color: DSColor.textSecondary)
        }
    }

    private func content(event: NightEvent) -> some View {
        let review = nights.nightReview(for: event)
        let snapshot = SummarySnapshot.make(
            event: event, review: review, drinkTypes: catalog.allDrinkTypes,
            morning: morningRow(), story: shownStory(event: event, review: review)
        )

        return ScrollView {
            SummaryContent(snapshot: snapshot, notes: $notes, notesSaved: notesSavedAt != nil,
                           actions: actions)
        }
        .background(DSColor.background)
        .summaryToolbar(canExportReport: snapshot.canExportReport,
                        onShareCard: { shareCard(event: event, review: review) },
                        onExportReport: { exportReport(event: event, review: review) })
        .sheet(item: $chartFocus) { focus in
            NightChartSheet(data: chartData(event: event, review: review), at: focus.time,
                            relatedTime: focus.relatedTime)
        }
        .navigationDestination(item: $destination) { destination in
            destinationView(destination, event: event, log: snapshot.log)
        }
        .navigationDestination(item: $openedPhoto) { photo in
            let destination = StoryScreen(eventId: eventId,
                                          openingPhoto: StoryOpeningPhoto(asset: photo.asset, image: photo.image))
            if reduceMotion {
                destination
            } else {
                destination.navigationTransition(.zoom(sourceID: photo.asset.id, in: photo.namespace))
            }
        }
        .fullScreenCover(isPresented: $showingVideo) {
            if let video = stories.savedVideo(of: eventId) { StoryMoviePreview(url: video) }
        }
        .sheet(item: $sharing) { ShareSheet(items: [$0.item]) }
        .onAppear {
            notes = event.notes ?? ""
            refreshStory(for: event)
        }
        .onChange(of: notes) { _, newValue in
            // Filling the field from the saved note is not an edit.
            guard newValue != (self.event?.notes ?? "") else { return }
            nightActions.saveNotes(eventId, newValue)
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
                if moment != nil { playHaptic(.selection) }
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
    private func destinationView(_ destination: SummaryDestination, event: NightEvent,
                                 log: [SummarySnapshot.LogRow]) -> some View {
        switch destination {
        case .story:
            RouteDestinationView(route: .stories(eventId))
        case .enableAIReports:
            RouteDestinationView(route: .enableAIReports)
        case .morningPlan:
            RecoveryPlanView(eventId: eventId)
                .endsAboveAppTabBar()
        case .analysis:
            CoachReportPage(item: OldNightReport.item(
                night: event, brief: reports.nightRecoveries.first { $0.id == eventId },
                showsCalories: profile.showsCalories), actions: .inert)
                .endsAboveAppTabBar()
        case .log:
            SummaryLogScreen(rows: log)
                .endsAboveAppTabBar()
        }
    }

    /// The morning row (`MorningSummaryRow`): the old report wins, then the
    /// plan, then the check-in; with AI reports off, the check-in asks to turn them on.
    private func morningRow() -> SummarySnapshot.Morning {
        let aiReportsOn = profile.userProfile.aiReportsEnabled == true
        switch reports.morningSummaryRow(eventId: eventId) {
        case .hidden:
            return .hidden
        case .oldReport:
            return .oldReport
        case .plan:
            guard let record = reports.morningPlans[eventId] else { return .hidden }
            return .plan(headline: record.plan.headline,
                         isRecovery: MorningPlanDisplay.isRecoveryMode(severity: record.severity))
        case .checkIn:
            guard aiReportsOn else { return .enableAI }
            return reports.buildingMorningPlanFor == eventId ? .building : .checkIn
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
        (story, storyHasMedia) = stories.summaryRow(of: event.id)
    }

    private func chartData(event: NightEvent, review: NightReview) -> NightBACChartData {
        NightBACChartData(
            eventStart: event.startTime, now: review.end, currentBAC: review.bac(at: review.end),
            samples: review.timeline, entries: review.entries, drinkTypes: catalog.allDrinkTypes,
            isFinished: event.endTime != nil
        )
    }

    private func confirmDelete() {
        settings.showNotice(Notice(
            icon: "trash.fill",
            tone: .danger,
            title: "Delete this night?",
            message: "Every drink, water and snack logged that night goes with it. This can't be undone.",
            actions: [
                NoticeAction("Delete", kind: .destructive) {
                    nightActions.delete(eventId)
                    dismiss()
                },
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }

    // MARK: Share

    private func shareCard(event: NightEvent, review: NightReview) {
        let card = NightShareCard(
            event: event,
            meanBAC: NightStats.meanBAC(review.log, drinkTypes: catalog.allDrinkTypes, profile: profile.userProfile),
            drinkCount: review.drinkCount,
            standardDrinks: review.standardDrinks,
            timeline: review.timeline,
            calories: review.showsCalories ? review.calories : nil,
            waterCount: review.waters.count
        )
        if let image = card.image() { sharing = SharedItem(item: image) }
    }

    private func exportReport(event: NightEvent, review: NightReview) {
        guard let report = event.aiReport else { return }
        let reportData = NightReportData(
            event: event,
            report: profile.shownReport(report),
            drinkCount: review.drinkCount,
            peakBAC: review.peak?.bac ?? 0,
            calories: review.showsCalories ? review.calories : nil,
            waterCount: review.waters.count,
            standardDrinks: review.standardDrinks,
            userProfile: profile.userProfile
        )
        if let url = exportNightReportPDF(reportData) { sharing = SharedItem(item: url) }
    }
}

/// What the share sheet sends: the night's card, or its report as a PDF.
private struct SharedItem: Identifiable {
    let id = UUID()
    let item: Any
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

/// `ActiveEventView` (Views/Event, rebuilt in B3 in parallel) still names the old view.
/// Delete this once that screen names `SummaryScreen`.
typealias SummaryView = SummaryScreen
