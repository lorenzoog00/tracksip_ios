import SwiftUI

/// The check-in card at the top of Home, for the night `AppState.morningCheckInEventId()`
/// names. Tapping it opens the check-in (RootView presents it from `Router.pendingCheckIn`).
struct MorningCheckInCard: View {
    let eventId: String
    @EnvironmentObject var appState: AppState
    @Environment(Router.self) private var router

    var body: some View {
        if let event = appState.events.first(where: { $0.id == eventId }) {
            MorningCheckInCardContent(
                model: .init(label: MorningPlanDisplay.checkInLabel(nightStart: event.startTime),
                             recap: appState.morningRecap(for: event),
                             aiReportsEnabled: appState.userProfile.aiReportsEnabled == true),
                checkIn: { router.open(.morningCheckIn(eventId: eventId, preselected: nil)) })
        }
    }
}
