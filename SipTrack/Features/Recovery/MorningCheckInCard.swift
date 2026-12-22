import SwiftUI

/// The check-in card at the top of Home, for the night `ReportsStore.morningCheckInEventId()`
/// names. Tapping it opens the check-in (RootView presents it from `Router.pendingCheckIn`).
struct MorningCheckInCard: View {
    let eventId: String
    @Environment(ReportsStore.self) private var reports
    @Environment(Router.self) private var router

    var body: some View {
        if let event = reports.night(eventId) {
            MorningCheckInCardContent(
                model: .init(label: MorningPlanDisplay.checkInLabel(nightStart: event.startTime),
                             recap: reports.morningRecap(for: event),
                             aiReportsEnabled: reports.aiReportsEnabled),
                checkIn: { router.open(.morningCheckIn(eventId: eventId, preselected: nil)) })
        }
    }
}
