import SwiftUI

/// The New Night sheet, from the tab bar's centre button or Getting Started. It reads the
/// profile and the running night, keeps what is set so far, starts the night and opens it.
struct NewNightScreen: View {
    /// Set when Getting Started opened the sheet: the night opens on that step's guide.
    var guideTarget: EventGuideTarget? = nil

    @Environment(ProfileStore.self) private var profileStore
    @Environment(NightStore.self) private var nights
    @Environment(NightActions.self) private var nightActions
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var draft = NewNightDraft()
    @State private var seeded = false
    /// Pushed from the country row: the drink-drive limit in Settings.
    @State private var showsDriveLimit = false

    private var profile: UserProfile { profileStore.userProfile }
    private var country: LegalBACLimit? { profile.legalBACLimit }

    var body: some View {
        NavigationStack {
            NewNightContent(model: model, draft: $draft, actions: NewNightContent.Actions(
                changeCountry: { showsDriveLimit = true },
                start: start
            ))
            .onAppear {
                draft.seed(from: profile, firstTime: !seeded)
                seeded = true
            }
            // The sheet's own stack has no `Route` table, so the page itself.
            .navigationDestination(isPresented: $showsDriveLimit) {
                DrinkDriveLimitScreen()
            }
            .navigationTitle("New Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var model: NewNightContent.Model {
        NewNightContent.Model(
            country: country.map { country in
                let limit = country.limit(for: profile.driverType)
                return NewNightContent.Model.Country(
                    flag: country.flagEmoji, name: country.name, driver: profile.driverType.displayName,
                    driverIcon: profile.driverType.icon, limit: BACFormat.percent(limit, .limit),
                    isZeroTolerance: limit == 0, note: country.note)
            },
            hasActiveNight: nights.activeEvent != nil,
            isGuided: guideTarget != nil)
    }

    private func start() {
        let countryLimit = country.map { $0.limit(for: profile.driverType) }
        let event = nightActions.start(draft.start(countryLimit: countryLimit))
        router.pendingEventRoute = guideTarget.map { .guidedEvent(event.id, $0) } ?? .event(event.id)
        dismiss()
    }
}
