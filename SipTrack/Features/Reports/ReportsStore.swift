import Foundation
import Observation

/// Where reports and plans are kept on the phone (`DataStore`).
protocol ReportsStorage: AnyObject {
    func loadNightRecoveries() -> [NightRecovery]
    func saveNightRecoveries(_ recoveries: [NightRecovery])
    func loadMorningPlans() -> [String: MorningRecord]
    func saveMorningPlans(_ plans: [String: MorningRecord])
    func loadOpenedMoments() -> OpenedMoments?
    func saveOpenedMoments(_ opened: OpenedMoments)
}

extension DataStore: ReportsStorage {}

/// The account's nights and logs a morning plan is written from, read from the app's state
/// when asked (`AppLifecycle` connects them).
struct ReportsNights {
    var uid: () -> String? = { nil }
    var profile: () -> UserProfile = { UserProfile() }
    var nights: () -> [NightEvent] = { [] }
    /// The night's own drinks, water and food (`NightStore.log(for:)`).
    var log: (NightEvent) -> NightLog = { NightLog($0, from: []) }
    var drinkTypes: () -> [DrinkType] = { DrinkType.presets }
    /// The ids of the photos the night took on this phone, oldest first (`NightPhotoStore`).
    var photos: (String) -> [String] = { _ in [] }
}

/// A night's morning recovery plan: asking the server for it, waiting for it, keeping it, and
/// the notifications that invite the check-in. Also keeps the recovery briefs older nights
/// were given before the plan, which are only read now (`OldNightReport` shows them).
@Observable
final class ReportsStore {
    /// Each night's recovery brief, from before the morning plan. A pending one has no report.
    var nightRecoveries: [NightRecovery] = []
    /// Each night's morning recovery plan, keyed by event id. Final once made.
    var morningPlans: [String: MorningRecord] = [:]
    /// The night whose morning plan is being built right now.
    var buildingMorningPlanFor: String?
    /// Nights whose plan request failed (a retry is allowed).
    var morningPlanFailed: Set<String> = []
    /// Nights the server had no plan for (nothing in the photo library fits that check-in):
    /// a friendly "no plan for this one", not an error.
    var morningPlanUnavailable: Set<String> = []

    /// Read from observable stores, so a screen that reads the nights through here draws
    /// again when they change.
    @ObservationIgnored var nights = ReportsNights()
    private let service: any ReportsService
    private let storage: any ReportsStorage
    private let pause: (Duration) async -> Void

    init(service: any ReportsService, storage: any ReportsStorage,
         pause: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.service = service
        self.storage = storage
        self.pause = pause
    }

    func night(_ eventId: String) -> NightEvent? { nights.nights().first { $0.id == eventId } }

    var aiReportsEnabled: Bool { nights.profile().aiReportsEnabled == true }

    func load() {
        nightRecoveries = storage.loadNightRecoveries()
        morningPlans = storage.loadMorningPlans()
    }

    /// The account was signed out: none of its reports stay, nor its morning notifications.
    func reset() {
        cancelMorningNotifications()
        cancelNotifications(prefix: NightMoment.notificationPrefix)
        nightRecoveries = []
        morningPlans = [:]
        morningPlanFailed = []
        morningPlanUnavailable = []
    }

    /// A deleted night's plan and old brief go with it, and its notifications.
    func forget(eventId: String) {
        if morningPlans.removeValue(forKey: eventId) != nil { storage.saveMorningPlans(morningPlans) }
        if nightRecoveries.contains(where: { $0.id == eventId }) {
            nightRecoveries.removeAll { $0.id == eventId }
            storage.saveNightRecoveries(nightRecoveries)
        }
        cancelMorningNotification(eventId: eventId)
        scheduleMemories()
    }

    /// Asks up to 15 times, 3 s apart, until `read` has an answer.
    private func poll<Value>(_ read: () async -> Value?) async -> Value? {
        for _ in 0..<15 {
            await pause(.seconds(3))
            if let value = await read() { return value }
        }
        return nil
    }

    // MARK: - Old recovery briefs

    /// Fetches the briefs an earlier version asked for and never got back: the server may have
    /// written them since. Nothing asks for a new brief any more; the morning plan took its place.
    func syncPendingRecoveries() {
        let pending = nightRecoveries.filter { $0.report == nil }
        guard !pending.isEmpty else { return }
        Task {
            for r in pending {
                guard let report = await service.recoveryBrief(eventId: r.id) else { continue }
                if let idx = nightRecoveries.firstIndex(where: { $0.id == r.id }) {
                    nightRecoveries[idx].report = report
                    storage.saveNightRecoveries(nightRecoveries)
                }
            }
        }
    }

    // MARK: - Morning recovery plan

    /// The night the Home check-in card is for, or nil: `MorningCheckIn.checkInEventId`
    /// over this account's nights, with every night that already has a morning plan,
    /// an old night report or an old recovery brief folded into `plannedIds`, so a
    /// morning plan never overwrites an old brief.
    func morningCheckInEventId(now: Date = Date()) -> String? {
        guard let uid = nights.uid() else { return nil }
        let mine = nights.nights().filter { $0.userId == uid }
        var planned = Set(morningPlans.keys)
        planned.formUnion(nightRecoveries.map(\.id))
        planned.formUnion(mine.filter { $0.aiReport != nil }.map(\.id))
        let drinkTypes = nights.drinkTypes()
        return MorningCheckIn.checkInEventId(
            events: mine,
            loggedServings: { night in
                ReportAlcoholDose(entries: nights.log(night).entries, drinkTypes: drinkTypes).loggedServings
            },
            plannedIds: planned, now: now
        )
    }

    /// What the night summary shows for this night (`MorningSummaryRow`).
    ///
    /// "Later" asks the Home card's own question at the night's morning time, so
    /// the "tomorrow morning" line follows exactly the same rules as the card
    /// that will replace it.
    func morningSummaryRow(eventId: String, now: Date = Date()) -> MorningSummaryRow {
        guard let event = night(eventId) else { return .hidden }
        let hasOldReport = event.aiReport != nil || nightRecoveries.contains { $0.id == eventId }
        let isCheckInNight = morningCheckInEventId(now: now) == eventId
        var isCheckInNightLater = false
        if !isCheckInNight, let end = event.endTime {
            let morning = MorningCheckIn.morningTime(nightEnd: end)
            isCheckInNightLater = now < morning && morningCheckInEventId(now: morning) == eventId
        }
        return .resolve(hasOldReport: hasOldReport, hasPlan: morningPlans[eventId] != nil,
                        isCheckInNight: isCheckInNight, isCheckInNightLater: isCheckInNightLater)
    }

    /// The check-in's one-line recap of the night (`MorningPlanDisplay.recap`).
    func morningRecap(for event: NightEvent) -> String {
        let night = nights.log(event)
        return MorningPlanDisplay.recap(
            drinks: NightStats.totalDrinks(night.entries),
            topDrink: MorningPlanDisplay.topDrinkName(entries: night.entries, drinkTypes: nights.drinkTypes()),
            ended: NightReview.time(event.endTime ?? Date()),
            waters: night.water.count
        )
    }

    /// Builds a night's morning plan from the check-in. A plan is final once it
    /// exists, and one request runs at a time.
    func requestMorningPlan(eventId: String, symptoms: Set<Symptom>) {
        guard buildingMorningPlanFor == nil, morningPlans[eventId] == nil, !symptoms.isEmpty,
              let event = nights.nights().first(where: { $0.id == eventId }), event.endTime != nil else { return }
        let payload = MorningCheckIn.payload(night: nights.log(event), drinkTypes: nights.drinkTypes(),
                                             profile: nights.profile(), symptoms: symptoms, now: Date())
        buildingMorningPlanFor = eventId
        morningPlanFailed.remove(eventId)
        morningPlanUnavailable.remove(eventId)
        Task {
            defer { buildingMorningPlanFor = nil }
            var response: MorningCheckIn.Response?
            var failure: Error?
            do {
                response = try await service.requestMorningPlan(eventId: eventId, payload: payload)
            } catch {
                failure = error
            }
            switch MorningCheckIn.outcome(for: failure, response: response) {
            case .ready(let record):
                storeMorningPlan(record)
            case .poll:
                // Another request for this night is still being built.
                if let record = await poll({ await self.service.morningPlan(eventId: eventId) }) {
                    storeMorningPlan(record)
                } else {
                    morningPlanFailed.insert(eventId)
                }
            case .locked:
                // The shared monthly budget ran out: a failure, never a paywall.
                morningPlanFailed.insert(eventId)
            case .unavailable:
                morningPlanUnavailable.insert(eventId)
            case .failed:
                morningPlanFailed.insert(eventId)
            }
        }
    }

    /// Re-reads a night's plan doc, e.g. to pick up a photo that was still being
    /// generated when the plan arrived.
    func refreshMorningPlan(eventId: String) async {
        guard let record = await service.morningPlan(eventId: eventId) else { return }
        // Stored dates lose their milliseconds, so compare what can change.
        if let stored = morningPlans[eventId], stored.plan == record.plan, stored.safety == record.safety {
            return
        }
        storeMorningPlan(record)
    }

    /// A photo still being generated when the plan arrived lands in the plan doc later:
    /// re-read it every 5 s for up to 60 s while the plan is on screen. The icon tile shows
    /// meanwhile, and stays if the photo never comes.
    func keepPhotosComing(eventId: String) async {
        for _ in 0..<MorningPlanDisplay.photoPollAttempts {
            guard let plan = morningPlans[eventId]?.plan, MorningPlanDisplay.hasMissingPhotos(plan) else { return }
            await pause(.seconds(MorningPlanDisplay.photoPollSeconds))
            if Task.isCancelled { return }
            await refreshMorningPlan(eventId: eventId)
        }
    }

    /// Brings back this account's recent plans after a reinstall or on a new
    /// phone. `morningPlans` lives on the device only, so without this past
    /// plans vanish and the latest night can offer its check-in again. Runs
    /// after the full pull has merged the nights; a plan already here stays.
    func restoreMorningPlans(uid: String) {
        Task {
            let window = TimeInterval(MorningCheckIn.restoreWindowDays) * 24 * 60 * 60
            let cloud = await service.morningPlans(uid: uid, since: Date().addingTimeInterval(-window))
            // Another account's plans must never land in this one.
            guard nights.uid() == uid, !cloud.isEmpty else { return }
            let merged = MorningCheckIn.mergedPlans(
                local: morningPlans, cloud: cloud, nights: Set(nights.nights().map(\.id)))
            guard merged.count > morningPlans.count else { return }
            morningPlans = merged
            storage.saveMorningPlans(morningPlans)
        }
    }

    private func storeMorningPlan(_ record: MorningRecord) {
        morningPlans[record.id] = record
        storage.saveMorningPlans(morningPlans)
        morningPlanFailed.remove(record.id)
        morningPlanUnavailable.remove(record.id)
        cancelMorningNotification(eventId: record.id)
    }

    /// Schedules the morning notification for a night that just ended, only when
    /// a plan can really be built and the night wasn't light
    /// (`MorningCheckIn.shouldNotify`).
    func scheduleMorningNotification(for eventId: String) {
        guard let event = nights.nights().first(where: { $0.id == eventId }), let end = event.endTime,
              MorningCheckIn.notificationDate(nightEnd: end, now: Date()) != nil else { return }
        let entries = nights.log(event).entries
        guard isWorthAMorning(entries) else { return }
        let text = MorningCheckIn.notificationText(
            weekday: MorningPlanDisplay.nightWeekday(start: event.startTime), photos: nights.photos(eventId).count,
            drinks: NightStats.totalDrinks(entries), quietMinutes: MorningCheckIn.quietStretch(between: entries.map(\.timestamp)))
        service.notify(MorningCheckIn.notificationRequest(eventId: eventId, nightEnd: end, text: text))
    }

    /// Whether a night with these drinks gets its morning notification.
    private func isWorthAMorning(_ entries: [DrinkEntry]) -> Bool {
        let dose = ReportAlcoholDose(entries: entries, drinkTypes: nights.drinkTypes())
        return MorningCheckIn.shouldNotify(standardDrinks: dose.standardDrinks, missingServings: dose.missingServings,
                                           signedIn: nights.uid() != nil, aiEnabled: aiReportsEnabled)
    }

    /// Removes one night's morning notification, queued or already delivered.
    private func cancelMorningNotification(eventId: String) {
        service.removeNotifications([MorningCheckIn.notificationId(eventId: eventId)])
    }

    /// Removes every morning notification, queued or delivered: a new night
    /// started (or the account changed), so no earlier night gets a check-in.
    func cancelMorningNotifications() { cancelNotifications(prefix: MorningCheckIn.notificationPrefix) }

    /// Removes every notification whose id starts with `prefix`, but the ones in `kept`.
    private func cancelNotifications(prefix: String, kept: Set<String> = []) {
        Task {
            let ids = await service.notificationIds(prefix: prefix).filter { !kept.contains($0) }
            if !ids.isEmpty { service.removeNotifications(ids) }
        }
    }
}

// MARK: - Nights that come back

extension ReportsStore: NightMomentsSource {
    /// How many weeks ahead the memories are queued: the app is opened again well before.
    private static let weeksQueued = 10

    /// Queues the coming weeks' memories, and takes away the ones that no longer hold: a night
    /// deleted, its photos gone, or memories turned off in Settings.
    func scheduleMemories(now: Date = Date()) {
        let day: TimeInterval = 86_400
        let memories = memories(from: now.addingTimeInterval(-Double(NightMemories.keptDays) * day),
                                to: now.addingTimeInterval(Double(Self.weeksQueued * 7) * day))
        cancelNotifications(prefix: NightMoment.notificationPrefix, kept: Set(memories.map(\.notificationId)))
        for memory in memories where memory.at > now { service.notify(memory.notificationRequest()) }
    }

    func recentMoments(now: Date) -> [NightMoment] {
        let from = now.addingTimeInterval(-Double(NightMemories.keptDays) * 86_400)
        let opened = openedMoments(now: now)
        return (memories(from: from, to: now) + mornings(from: from, to: now)).map { moment in
            var moment = moment
            moment.opened = moment.at <= opened.since || opened.ids.contains(moment.id)
            return moment
        }
    }

    func momentsOpened(eventId: String) {
        let now = Date()
        var opened = openedMoments(now: now)
        // Only the ids still in the bell are kept, so the list never grows.
        opened.ids = Set(recentMoments(now: now).filter { $0.opened || $0.eventId == eventId }.map(\.id))
        storage.saveOpenedMoments(opened)
    }

    /// The first time, everything until now counts as seen: a month of nights isn't news.
    private func openedMoments(now: Date) -> OpenedMoments {
        if let opened = storage.loadOpenedMoments() { return opened }
        let opened = OpenedMoments(since: now)
        storage.saveOpenedMoments(opened)
        return opened
    }

    private var ended: [NightEvent] {
        guard let uid = nights.uid() else { return [] }
        return nights.nights().filter { $0.userId == uid && $0.endTime != nil }
    }

    /// The nights with photos that come back in between, one a week. A week more on each side
    /// is weighed too, so a week cut by either end picks the same one.
    private func memories(from: Date, to: Date) -> [NightMoment] {
        guard nights.profile().notifications.bringsMemories else { return [] }
        let week: TimeInterval = 7 * 86_400
        let all = ended.flatMap { night in
            let dates = NightMemories.dates(nightStart: night.startTime, from: from.addingTimeInterval(-week),
                                            to: to.addingTimeInterval(week))
            // The photos are only counted, and the peak worked out, for a night that comes back.
            guard !dates.isEmpty, !nights.photos(night.id).isEmpty,
                  NightStats.peakBAC(nights.log(night), drinkTypes: nights.drinkTypes(),
                                     profile: nights.profile()) < NightMemories.peakLimit else { return [NightMoment]() }
            return dates.map { moment($0.kind, of: night, at: $0.at) }
        }
        return NightMemories.onePerWeek(all).filter { $0.at > from && $0.at <= to }
    }

    /// The nights whose morning notification went out in between: a night begun before then
    /// took the earlier one's away.
    private func mornings(from: Date, to: Date) -> [NightMoment] {
        ended.compactMap { night in
            guard let end = night.endTime else { return nil }
            let at = MorningCheckIn.morningTime(nightEnd: end)
            guard at > from, at <= to, isWorthAMorning(nights.log(night).entries),
                  !nights.nights().contains(where: { $0.id != night.id && $0.startTime >= end && $0.startTime < at })
            else { return nil }
            return moment(.ready(weekday: MorningPlanDisplay.nightWeekday(start: night.startTime)), of: night, at: at)
        }
    }

    private func moment(_ kind: NightMoment.Kind, of night: NightEvent, at: Date) -> NightMoment {
        let photos = nights.photos(night.id)
        return NightMoment(kind: kind, eventId: night.id, at: at, photos: photos.count,
                           drinks: NightStats.totalDrinks(nights.log(night).entries),
                           coverId: photos.isEmpty ? nil : photos[photos.count / 2])
    }
}
