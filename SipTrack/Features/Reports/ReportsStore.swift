import Foundation
import Observation
import UserNotifications

/// Where reports and plans are kept on the phone (`DataStore`).
protocol ReportsStorage: AnyObject {
    func loadNightRecoveries() -> [NightRecovery]
    func saveNightRecoveries(_ recoveries: [NightRecovery])
    func loadMorningPlans() -> [String: MorningRecord]
    func saveMorningPlans(_ plans: [String: MorningRecord])
}

extension DataStore: ReportsStorage {}

/// The account's nights and logs a report is written from, read from the app's state when
/// asked (`AppState` connects them), and what a report changes back there.
struct ReportsNights {
    var uid: () -> String? = { nil }
    var profile: () -> UserProfile = { UserProfile() }
    var nights: () -> [NightEvent] = { [] }
    var drinks: () -> [DrinkEntry] = { [] }
    var waters: () -> [WaterEntry] = { [] }
    var foods: () -> [FoodEntry] = { [] }
    var drinkTypes: () -> [DrinkType] = { DrinkType.presets }
    /// Keeps a finished night report on its night.
    var saveReport: (_ eventId: String, _ report: String) -> Void = { _, _ in }
    /// Says why a request failed (`AppState.reportErrorMessage`).
    var showError: (Error) -> Void = { _ in }
}

/// A night's report, its old recovery brief and its morning recovery plan: asking the server
/// for them, waiting for them, keeping them, and the notifications that say they are ready.
@Observable
final class ReportsStore {
    /// Each night's recovery brief, from before the morning plan. A pending one has no report.
    var nightRecoveries: [NightRecovery] = []
    var generatingReportForEventId: String?
    var failedReportEventIds: Set<String> = []
    var generatingRecoveryForEventId: String?
    var failedRecoveryEventIds: Set<String> = []
    /// Each night's morning recovery plan, keyed by event id. Final once made.
    var morningPlans: [String: MorningRecord] = [:]
    /// The night whose morning plan is being built right now.
    var buildingMorningPlanFor: String?
    /// Nights whose plan request failed (a retry is allowed).
    var morningPlanFailed: Set<String> = []
    /// Nights the server had no plan for (nothing in the photo library fits that check-in):
    /// a friendly "no plan for this one", not an error.
    var morningPlanUnavailable: Set<String> = []

    @ObservationIgnored var nights = ReportsNights()
    /// Bumped as the app's state changes (`nightsChanged`), so a screen that reads the nights
    /// through this store draws again, as one that observed the state did.
    private var nightsRevision = 0
    private let service: any ReportsService
    private let storage: any ReportsStorage
    private let pause: (Duration) async -> Void

    init(service: any ReportsService, storage: any ReportsStorage,
         pause: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.service = service
        self.storage = storage
        self.pause = pause
    }

    private var source: ReportsNights {
        _ = nightsRevision
        return nights
    }

    func nightsChanged() { nightsRevision &+= 1 }

    func night(_ eventId: String) -> NightEvent? { source.nights().first { $0.id == eventId } }

    var aiReportsEnabled: Bool { source.profile().aiReportsEnabled == true }

    func load() {
        nightRecoveries = storage.loadNightRecoveries()
        morningPlans = storage.loadMorningPlans()
    }

    /// The account was signed out: none of its reports stay, nor its morning notifications.
    func reset() {
        cancelMorningNotifications()
        nightRecoveries = []
        morningPlans = [:]
        morningPlanFailed = []
        morningPlanUnavailable = []
    }

    /// A deleted night's plan and old brief go with it, and its morning notification.
    func forget(eventId: String) {
        if morningPlans.removeValue(forKey: eventId) != nil { storage.saveMorningPlans(morningPlans) }
        if nightRecoveries.contains(where: { $0.id == eventId }) {
            nightRecoveries.removeAll { $0.id == eventId }
            storage.saveNightRecoveries(nightRecoveries)
        }
        cancelMorningNotification(eventId: eventId)
    }

    /// Asks up to 15 times, 3 s apart, until `read` has an answer.
    private func poll<Value>(_ read: () async -> Value?) async -> Value? {
        for _ in 0..<15 {
            await pause(.seconds(3))
            if let value = await read() { return value }
        }
        return nil
    }

    private func calories(_ eventId: String, _ source: ReportsNights) -> Double {
        NightStats.totalCalories(source.drinks().filter { $0.eventId == eventId }, drinkTypes: source.drinkTypes())
    }

    // MARK: - Night report

    func generateAiReport(for eventId: String) {
        let source = self.source
        let profile = source.profile()
        guard profile.aiReportsEnabled == true else { return }
        guard generatingReportForEventId == nil else { return }
        guard let event = source.nights().first(where: { $0.id == eventId }),
              let endTime = event.endTime else { return }
        if event.aiReport?.hasPrefix(ReportAlcoholDose.reportHeading) == true { return }
        let drinkTypes = source.drinkTypes()
        let allDrinks = source.drinks()
        let eventEntries = allDrinks.filter { $0.eventId == eventId }
        let eventWater = source.waters().filter { $0.eventId == eventId }
        let eventFoodEntries = source.foods().filter { $0.eventId == eventId }
        let dose = ReportAlcoholDose(entries: eventEntries, drinkTypes: drinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: eventEntries,
            drinkTypes: drinkTypes,
            profile: profile,
            eventStart: event.startTime
        )
        let peakPoint = timeline.max(by: { $0.bac < $1.bac })
        let peakBAC = peakPoint?.bac ?? 0
        let peakBacTime: String = {
            guard let date = peakPoint?.date else { return "" }
            let f = DateFormatter(); f.timeStyle = .short
            return f.string(from: date)
        }()
        let durationMinutes = Int(event.duration / 60)
        let nightOutcome: String = {
            if dose.grams == 0, dose.missingServings == 0 { return "sober" }
            if dose.missingServings > 0 { return "heavy" }
            if let target = event.targetBAC { return peakBAC <= target ? "solid" : "heavy" }
            return peakBAC <= 0.06 ? "solid" : "heavy"
        }()

        let cals = calories(eventId, source)
        let thirtyDaysAgo = event.startTime.addingTimeInterval(-30 * 24 * 3600)
        let uid = source.uid()
        let recentDoses = source.nights().filter {
            $0.userId == uid && ($0.endTime ?? .distantFuture) <= event.startTime
            && $0.id != eventId && $0.startTime >= thirtyDaysAgo
        }.map { recent in
            ReportAlcoholDose(entries: allDrinks.filter { $0.eventId == recent.id }, drinkTypes: drinkTypes)
        }.filter { $0.missingServings == 0 }
        let dayOfWeekFmt = AppDates.formatter("EEEE")
        let dayOfWeek = dayOfWeekFmt.string(from: event.startTime)
        let currentYear = Calendar.current.component(.year, from: Date())

        var params: [String: Any] = [
            "eventId": eventId,
            "durationMinutes": durationMinutes,
            "peakBac": peakBAC,
            "peakBacTime": peakBacTime,
            "waterMl": eventWater.reduce(0) { $0 + $1.volumeMl },
            "userSex": profile.sex.rawValue,
            "userWeightKg": profile.weightKg,
            "dayOfWeek": dayOfWeek,
            "stomachState": (event.stomachState ?? .empty).rawValue,
            "foodEntryCount": eventFoodEntries.count,
        ]
        if profile.showCalories { params["totalCalories"] = cals }
        if let name = event.name { params["eventName"] = name }
        if let birthYear = profile.birthYear { params["userAge"] = currentYear - birthYear }
        params["nightOutcome"] = nightOutcome
        params.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if !recentDoses.isEmpty, dose.missingServings == 0 {
            params["avgStandardDrinksLast30Days"] = recentDoses.reduce(0) { $0 + $1.standardDrinks } / Double(recentDoses.count)
        }
        if event.drivingMode {
            params["drivingMode"] = true
            params["drivingLimit"] = event.bacLimit ?? profile.resolvedBACLimit
        }

        // Tonight's goal (targetBAC)
        if let target = event.targetBAC {
            params["targetBAC"] = target
            let overTarget = timeline.filter { $0.bac >= target }
            params["exceededTarget"]     = !overTarget.isEmpty
            params["minutesOverTarget"]  = overTarget.count * 5
        }

        let eventDisplayName = event.displayName
        generatingReportForEventId = eventId
        failedReportEventIds.remove(eventId)
        Task {
            defer { generatingReportForEventId = nil }
            do {
                try await service.pushNight(event)
                try await service.requestNightReport(eventId: eventId, data: params)
                let report = await poll {
                    await self.service.nightReport(eventId: eventId)
                        .flatMap { $0.hasPrefix(ReportAlcoholDose.reportHeading) ? $0 : nil }
                }
                guard let report else {
                    failedReportEventIds.insert(eventId)
                    return
                }
                nights.saveReport(eventId, report)
                notifyReportReady(eventName: eventDisplayName)
            } catch {
                nights.showError(error)
                failedReportEventIds.insert(eventId)
            }
        }
    }

    func retryNightReport(eventId: String) {
        failedReportEventIds.remove(eventId)
        generateAiReport(for: eventId)
    }

    private func notifyReportReady(eventName: String) {
        let content = UNMutableNotificationContent()
        content.title = "Your night report is ready"
        content.body = "\(eventName) — tap to read your personalized health summary."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        service.notify(UNNotificationRequest(identifier: "siptrack.ai-report", content: content, trigger: trigger))
    }

    // MARK: - Recovery brief

    /// Whether a recovery brief may be requested from the model: the AI switch is on,
    /// the account is signed in, and this night has not been asked for yet.
    nonisolated static func canRequestRecoveryBrief(
        aiReportsEnabled: Bool,
        signedIn: Bool,
        alreadyRequested: Bool
    ) -> Bool {
        aiReportsEnabled && signedIn && !alreadyRequested
    }

    static func recoverySeverity(peakBAC: Double, hydration: BACCalculator.HydrationLevel) -> RecoverySeverity {
        if peakBAC >= 0.15 || (peakBAC >= 0.10 && hydration == .none) { return .rough }
        if peakBAC < 0.06 || (peakBAC < 0.08 && hydration == .great) { return .mild }
        return .moderate
    }

    func generateRecoveryBrief(for eventId: String) {
        let source = self.source
        let profile = source.profile()
        guard Self.canRequestRecoveryBrief(
            aiReportsEnabled: profile.aiReportsEnabled == true,
            signedIn: source.uid() != nil,
            alreadyRequested: nightRecoveries.contains(where: { $0.id == eventId })
        ) else { return }
        guard let event = source.nights().first(where: { $0.id == eventId }),
              let endTime = event.endTime else { return }

        let drinkTypes = source.drinkTypes()
        let evEntries = source.drinks().filter { $0.eventId == eventId }
        guard !evEntries.isEmpty else { return }
        let evWater = source.waters().filter { $0.eventId == eventId }
        let dose = ReportAlcoholDose(entries: evEntries, drinkTypes: drinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: evEntries, drinkTypes: drinkTypes,
            profile: profile, eventStart: event.startTime
        )
        let peakBAC = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
        let drinkCount = evEntries.reduce(0) { $0 + $1.quantity }
        let hydration = BACCalculator.hydrationLevel(waterEntries: evWater, drinkCount: drinkCount)
        let severity = Self.recoverySeverity(peakBAC: peakBAC, hydration: hydration)

        let placeholder = NightRecovery(id: eventId, severity: severity, report: nil, createdAt: Date())
        nightRecoveries.append(placeholder)
        storage.saveNightRecoveries(nightRecoveries)

        let currentYear = Calendar.current.component(.year, from: Date())
        var requestData: [String: Any] = [
            "userSex": profile.sex.rawValue,
            "userWeightKg": profile.weightKg,
            "peakBac": peakBAC,
            "waterMl": evWater.reduce(0) { $0 + $1.volumeMl },
        ]
        if profile.showCalories { requestData["totalCalories"] = calories(eventId, source) }
        requestData.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if let birthYear = profile.birthYear { requestData["userAge"] = currentYear - birthYear }

        Task {
            generatingRecoveryForEventId = eventId
            failedRecoveryEventIds.remove(eventId)
            defer { generatingRecoveryForEventId = nil }
            let payload: [String: Any] = [
                "status": "pending",
                "created_at": Date().timeIntervalSince1970 * 1000,
                "request_data": requestData
            ]
            do {
                try await service.requestRecoveryBrief(eventId: eventId, data: payload)
                guard let report = await poll({ await self.service.recoveryBrief(eventId: eventId) }) else {
                    failedRecoveryEventIds.insert(eventId)
                    return
                }
                if let idx = nightRecoveries.firstIndex(where: { $0.id == eventId }) {
                    nightRecoveries[idx].report = report
                    storage.saveNightRecoveries(nightRecoveries)
                }
                // Only once there is something to read. Scheduling this before the
                // request meant a refused quota, a network failure or a timed-out
                // poll still woke the user at 8am for a brief that never arrived.
                notifyRecoveryReady(for: event)
            } catch {
                nights.showError(error)
                failedRecoveryEventIds.insert(eventId)
            }
        }
    }

    func retryRecoveryBrief(eventId: String) {
        guard generatingRecoveryForEventId != eventId else { return }
        nightRecoveries.removeAll { $0.id == eventId && $0.report == nil }
        failedRecoveryEventIds.remove(eventId)
        generateRecoveryBrief(for: eventId)
    }

    /// Fetches the briefs still pending from an earlier run.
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

    private func notifyRecoveryReady(for event: NightEvent) {
        let cal = Calendar.current
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: event.startTime) else { return }
        var comps = cal.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = 8; comps.minute = 0
        guard let fireDate = cal.date(from: comps), fireDate > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Recovery Brief Ready"
        content.body = "\(event.displayName) — your morning recovery guide is ready."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        service.notify(UNNotificationRequest(identifier: "siptrack.recovery-\(event.id)",
                                             content: content, trigger: trigger))
    }

    // MARK: - Morning recovery plan

    /// The night the Home check-in card is for, or nil: `MorningCheckIn.checkInEventId`
    /// over this account's nights, with every night that already has a morning plan,
    /// an old night report or an old recovery brief folded into `plannedIds`, so a
    /// morning plan never overwrites an old brief.
    func morningCheckInEventId(now: Date = Date()) -> String? {
        let source = self.source
        guard let uid = source.uid() else { return nil }
        let mine = source.nights().filter { $0.userId == uid }
        var planned = Set(morningPlans.keys)
        planned.formUnion(nightRecoveries.map(\.id))
        planned.formUnion(mine.filter { $0.aiReport != nil }.map(\.id))
        let drinks = source.drinks()
        let drinkTypes = source.drinkTypes()
        return MorningCheckIn.checkInEventId(
            events: mine,
            loggedServings: { night in
                ReportAlcoholDose(entries: drinks.filter { $0.eventId == night.id },
                                  drinkTypes: drinkTypes).loggedServings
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
        let source = self.source
        let nightEntries = source.drinks().filter { $0.eventId == event.id }
        return MorningPlanDisplay.recap(
            drinks: nightEntries.reduce(0) { $0 + $1.quantity },
            topDrink: MorningPlanDisplay.topDrinkName(entries: nightEntries, drinkTypes: source.drinkTypes()),
            ended: (event.endTime ?? Date()).formatted(date: .omitted, time: .shortened),
            waters: source.waters().filter { $0.eventId == event.id }.count
        )
    }

    /// Builds a night's morning plan from the check-in. A plan is final once it
    /// exists, and one request runs at a time.
    func requestMorningPlan(eventId: String, symptoms: Set<Symptom>) {
        let source = self.source
        guard buildingMorningPlanFor == nil, morningPlans[eventId] == nil, !symptoms.isEmpty,
              let event = source.nights().first(where: { $0.id == eventId }), event.endTime != nil else { return }
        let payload = MorningCheckIn.payload(
            event: event, entries: source.drinks(), waters: source.waters(), foods: source.foods(),
            drinkTypes: source.drinkTypes(), profile: source.profile(), symptoms: symptoms, now: Date()
        )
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
        let source = self.source
        guard let event = source.nights().first(where: { $0.id == eventId }), let end = event.endTime,
              MorningCheckIn.notificationDate(nightEnd: end, now: Date()) != nil else { return }
        let dose = ReportAlcoholDose(entries: source.drinks().filter { $0.eventId == eventId },
                                     drinkTypes: source.drinkTypes())
        guard MorningCheckIn.shouldNotify(
            standardDrinks: dose.standardDrinks, missingServings: dose.missingServings,
            signedIn: source.uid() != nil, aiEnabled: source.profile().aiReportsEnabled == true
        ) else { return }
        service.notify(MorningCheckIn.notificationRequest(eventId: eventId, nightEnd: end))
    }

    /// Removes one night's morning notification, queued or already delivered.
    private func cancelMorningNotification(eventId: String) {
        service.removeNotifications([MorningCheckIn.notificationId(eventId: eventId)])
    }

    /// Removes every morning notification, queued or delivered: a new night
    /// started (or the account changed), so no earlier night gets a check-in.
    func cancelMorningNotifications() {
        Task {
            let ids = await service.notificationIds(prefix: MorningCheckIn.notificationPrefix)
            if !ids.isEmpty { service.removeNotifications(ids) }
        }
    }
}
