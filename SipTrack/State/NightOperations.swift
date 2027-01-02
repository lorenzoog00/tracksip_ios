import Foundation

/// Every change to a night and its log: starting, ending, editing and deleting a night, and
/// each drink, glass of water and bite of food added, edited, removed or put back. `NightStore`
/// keeps the data; this runs what each change does beyond it, in order: the haptic, the
/// warnings, the Live Activity, the photo nudge, the cloud, the Watch, what friends see and
/// the stats card, and the "Night over" screen.
///
/// In `State/` with `LiveNightController`: it decides what happens across several stores and
/// system services. `AppLifecycle` builds it and hands it the cloud push (`CloudSync.push`).
@MainActor
@Observable
final class NightOperations {
    /// Sends one change to the account in the background.
    typealias Push = @MainActor (@escaping () async throws -> Void) -> Void

    /// Set by `AppContainer`; silent in tests.
    @ObservationIgnored var monitoring: any Monitoring = SilentMonitoring()

    /// The night that just ended, until its "Night over" screen is closed (`NightOverHost`).
    private(set) var nightEnding: NightEnding? = NightEnding.unseen()

    @ObservationIgnored private let nightStore: NightStore
    @ObservationIgnored private let liveNight: LiveNightController
    @ObservationIgnored private let sharedNight: SharedNightSync
    @ObservationIgnored private let profileStats: ProfileStatsPublisher
    @ObservationIgnored private let photoNudge: PhotoNudgeStore
    @ObservationIgnored private let reports: ReportsStore
    @ObservationIgnored private let push: Push

    init(nights: NightStore, liveNight: LiveNightController, sharedNight: SharedNightSync,
         profileStats: ProfileStatsPublisher, photoNudge: PhotoNudgeStore, reports: ReportsStore, push: @escaping Push) {
        nightStore = nights
        self.liveNight = liveNight
        self.sharedNight = sharedNight
        self.profileStats = profileStats
        self.photoNudge = photoNudge
        self.reports = reports
        self.push = push
    }

    private var activeEvent: NightEvent? { nightStore.activeEvent }

    // MARK: - Events

    @discardableResult
    func createEvent(name: String?, drivingMode: Bool, bacLimit: Double?, targetBAC: Double? = nil,
                     startTime: Date = Date(), stomachState: StomachState = .empty, incognito: Bool? = nil) -> NightEvent {
        // Whole seconds, as the phone stores it: a start with fractions of a second came
        // back different after a relaunch and moved the night's keys (`SharedNight.wholeSecond`).
        let startTime = SharedNight.wholeSecond(startTime)
        // The night friends see until this one replaces it.
        sharedNight.ensureEndedCopy()
        // A new night ends the previous night's check-in, notification included.
        reports.cancelMorningNotifications()
        setNightEnding(nil)
        let incognito = Self.resolveIncognito(incognito, profileDefault: nightStore.sources.profile().incognitoByDefault)
        let event = nightStore.createEvent(name: name, drivingMode: drivingMode, bacLimit: bacLimit,
                                           userId: nightStore.sources.uid(), startTime: startTime) {
            $0.incognito = incognito
            $0.stomachState = stomachState
            $0.stomachStateTimestamp = startTime
            $0.targetBAC = targetBAC
        }
        monitoring.event(.nightStarted)
        monitoring.step("night", "event=\(Breadcrumb.short(event.id)) start=\(SharedNight.startMs(ofLocalNight: event.startTime))")
        Haptics.shared.play(.light)
        sendNight(event)
        WatchBridge.shared.pushState()
        liveNight.nightStarted(event)
        sharedNight.sync()
        return event
    }

    func endEvent(_ id: String, at end: Date = Date(), how: NightEnding.How = .you) {
        updateEvent(id: id) { $0.endTime = end }
        setNightEnding(NightEnding(eventId: id, how: how))
        if let haptic = how.haptic { Haptics.shared.play(haptic) }
        liveNight.nightEnded()
        WatchBridge.shared.pushState()
        // No night report or recovery brief any more: the morning check-in
        // builds a recovery plan instead.
        reports.scheduleMorningNotification(for: id)
        reports.scheduleMemories()
        sharedNight.sync()
        profileStats.publish()
    }

    private func setNightEnding(_ ending: NightEnding?) {
        nightEnding = ending
        NightEnding.saveUnseen(ending)
    }

    /// Its screen is on: the next launch doesn't play it again.
    func nightEndingPlayed() {
        NightEnding.saveUnseen(nil)
    }

    /// The screen was closed, or a sign-out wiped the account.
    func nightEndingClosed() {
        setNightEnding(nil)
    }

    /// nil means the caller didn't choose (Watch, intents): use the profile default.
    nonisolated static func resolveIncognito(_ explicit: Bool?, profileDefault: Bool) -> Bool {
        explicit ?? profileDefault
    }

    func updateEventNotes(id: String, notes: String) {
        updateEvent(id: id) { $0.notes = notes }
    }

    func deleteEvent(_ id: String) {
        let wasShared = sharedNight.sharedEvent()?.id == id
        let deleted = nightStore.events.first { $0.id == id }
        nightStore.deleteEvent(id)
        reports.forget(eventId: id)
        liveNight.refreshWaterReminder()
        send(.night(id), deleting: true) { try await FirebaseManager.shared.deleteEvent(id) }
        // The night's plan doc (or old brief) goes with it: a plan holds that
        // morning's symptoms, and a reinstall would otherwise restore it.
        push { try await FirebaseManager.shared.deleteNightRecovery(eventId: id) }
        sharedNight.nightDeleted(deleted, wasShared: wasShared)
        profileStats.publish()
        // Its queued photos leave the queue (and "Posting…") now; any that may have posted
        // are deleted from the server by the sweep.
        PhotoPostCenter.shared.resume()
    }

    private func updateEvent(id: String, explicitIncognito: Bool = false,
                             mutate: (inout NightEvent) -> Void) {
        guard let updated = nightStore.updateEvent(id: id, mutate: mutate) else { return }
        sendNight(updated, explicitIncognito: explicitIncognito)
    }

    /// The night's document, which carries its water and food as they are now.
    private func sendNight(_ night: NightEvent, explicitIncognito: Bool = false) {
        let logs = nightStore.logs(of: night.id)
        send(.night(night.id)) { try await FirebaseManager.shared.pushEvent(night, logs: logs, explicitIncognito: explicitIncognito) }
    }

    /// Water or food changed: the night goes up again with them.
    private func logsChanged(on eventId: String?) {
        if let night = nightStore.events.first(where: { $0.id == eventId }) { sendNight(night) }
    }

    /// Sends one write of a night or a drink, marked in the ledger until the account has it
    /// (`CloudLedger`): until then a pull keeps this phone's copy.
    private func send(_ key: CloudLedger.Key, deleting: Bool = false, _ write: @escaping () async throws -> Void) {
        let number = nightStore.beginCloudWrite(key)
        push { [nightStore] in
            try await write()
            await nightStore.finishCloudWrite(key, write: number, deleted: deleting)
        }
    }

    // MARK: - A drink's dose

    /// Before `type` changes or goes, the drinks logged with it keep its volume and strength as
    /// their own: a drink stores only the type's id, so its dose and BAC would follow the type.
    func keepDose(of type: DrinkType) {
        for entry in nightStore.entries
        where entry.drinkTypeId == type.id && (entry.volumeOverrideMl == nil || entry.abvOverride == nil) {
            var kept = entry
            (kept.volumeOverrideMl, kept.abvOverride) = (entry.volumeOverrideMl ?? type.defaultVolumeMl, entry.abvOverride ?? type.defaultAbv)
            nightStore.updateDrink(kept)
            send(.drink(kept.id)) { try await FirebaseManager.shared.pushEntry(kept) }
        }
    }

    // MARK: - The account's changes

    /// An ended night another device deleted: it goes from this phone, with its logs, its
    /// photos and its check-in. Nothing is sent: the account no longer has it.
    func nightDeletedElsewhere(_ id: String) {
        nightStore.deleteEvent(id)
        reports.forget(eventId: id)
        liveNight.refreshWaterReminder()
    }

    // MARK: - Entries

    /// Returns the new entry's id, for an undo offered somewhere other than the toast.
    @discardableResult
    func addDrink(eventId: String, drinkTypeId: String, quantity: Int = 1, comment: String? = nil,
                  volumeOverride: Double? = nil, abvOverride: Double? = nil, servingSizeLabel: String? = nil) -> String {
        // First, so the tap is felt with the finger and not after the save.
        Haptics.shared.play(.pourEnd)
        let entry = nightStore.addDrink(
            eventId: eventId, drinkTypeId: drinkTypeId, quantity: quantity, comment: comment,
            volumeOverride: volumeOverride, abvOverride: abvOverride, servingSizeLabel: servingSizeLabel
        )
        monitoring.event(.drinkLogged)
        nightStore.drinkUndo.offer(entry)
        liveNight.checkWarnings(afterDrinkOn: eventId)
        // Before the lock screen updates, so its camera button says "Add photo" with it.
        photoNudge.drinkLogged(on: eventId, incognito: nightStore.events.first { $0.id == eventId }?.isIncognito ?? true,
                               activeEventId: activeEvent?.id)
        liveNight.nightChanged(eventId)
        send(.drink(entry.id)) { try await FirebaseManager.shared.pushEntry(entry) }
        WatchBridge.shared.pushState()
        sharedNight.sync()
        liveNight.refreshIdleReminder()
        return entry.id
    }

    func updateEntry(_ entry: DrinkEntry) {
        nightStore.updateDrink(entry)
        send(.drink(entry.id)) { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// Puts a removed drink back as it was: no new-drink buzz, toast or warnings.
    func restoreEntry(_ entry: DrinkEntry) {
        guard hasNight(entry.eventId), nightStore.restoreDrink(entry) else { return }
        send(.drink(entry.id)) { try await FirebaseManager.shared.pushEntry(entry) }
        entriesChanged(on: entry.eventId)
    }

    /// A drink already in the night changed: the lock screen, watch and friends follow.
    private func entriesChanged(on eventId: String) {
        if activeEvent?.id == eventId {
            // Warnings on screen were worked out with the old drink.
            liveNight.dismissWarnings()
            liveNight.nightChanged(eventId)
        }
        WatchBridge.shared.pushState()
        sharedNight.sync()
        liveNight.refreshIdleReminder()
    }

    func deleteEntry(_ id: String) {
        let releasesLatch = liveNight.ceilingLatchReleases(removingEntry: id)
        // Takes its undo toast down with it.
        nightStore.deleteDrink(id)
        send(.drink(id), deleting: true) { try await FirebaseManager.shared.deleteEntry(id) }
        // Warnings on screen were computed with the drink in the night.
        liveNight.dismissWarnings()
        // Undoing a drink changes the curve, so the lock screen and the push
        // server need the new one; before this they kept counting the drink.
        if let active = activeEvent {
            if releasesLatch { liveNight.releaseCeilingLatch(eventId: active.id) }
            liveNight.nightChanged(active.id)
        }
        WatchBridge.shared.pushState()
        sharedNight.sync()
        liveNight.refreshIdleReminder()
    }

    func undoLastEntry() {
        guard let entry = nightStore.drinkUndo.take() else { return }
        Haptics.shared.play(.light)
        deleteEntry(entry.id)
    }

    /// A glass of water; nil is the person's usual glass (`NightStore.usualWaterMl`), as a
    /// quick add from the lock screen, the Watch or a notice logs it.
    func addWater(eventId: String, volumeMl: Double? = nil) {
        Haptics.shared.play(.light)
        let entry = nightStore.addWater(eventId: eventId, volumeMl: volumeMl ?? nightStore.usualWaterMl)
        nightStore.waterUndo.offer(entry)
        logsChanged(on: eventId)
        liveNight.refreshWaterReminder()
        if activeEvent?.id == eventId { liveNight.nightChanged(eventId) }
        WatchBridge.shared.pushState()
    }

    func undoLastWaterEntry() {
        guard let entry = nightStore.waterUndo.take() else { return }
        Haptics.shared.play(.light)
        deleteWaterEntry(entry.id)
    }

    func deleteWaterEntry(_ id: String) {
        // Its "added" toast goes with it.
        let eventId = nightStore.waterEntries.first { $0.id == id }?.eventId
        nightStore.deleteWater(id)
        logsChanged(on: eventId)
        liveNight.refreshWaterReminder()
        if let active = activeEvent { liveNight.nightChanged(active.id) }
    }

    func restoreWaterEntry(_ entry: WaterEntry) {
        guard hasNight(entry.eventId), nightStore.restoreWater(entry) else { return }
        logsChanged(on: entry.eventId)
        liveNight.refreshWaterReminder()
        if activeEvent?.id == entry.eventId { liveNight.nightChanged(entry.eventId) }
    }

    // MARK: - Food

    func addFoodEntry(eventId: String, type: StomachState) {
        Haptics.shared.play(.light)
        nightStore.addFood(eventId: eventId, type: type)
        logsChanged(on: eventId)
        sharedNight.sync()
        liveNight.refreshIdleReminder()
        // Food changes how fast the drinks are taken up: the card's curve is no longer right.
        if activeEvent?.id == eventId { liveNight.nightChanged(eventId) }
    }

    func deleteFoodEntry(_ id: String) {
        let eventId = nightStore.foodEntries.first { $0.id == id }?.eventId
        nightStore.deleteFood(id)
        logsChanged(on: eventId)
        sharedNight.sync()
    }

    func restoreFoodEntry(_ entry: FoodEntry) {
        guard hasNight(entry.eventId), nightStore.restoreFood(entry) else { return }
        logsChanged(on: entry.eventId)
        sharedNight.sync()
        liveNight.refreshIdleReminder()
    }

    /// A log is put back only into a night that is still here.
    private func hasNight(_ eventId: String) -> Bool {
        nightStore.events.contains { $0.id == eventId }
    }
}
