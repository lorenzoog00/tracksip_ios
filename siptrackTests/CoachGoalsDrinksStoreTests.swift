import Foundation
import Testing
import UserNotifications
@testable import siptrack

// The logic of Coach, goals and drinks that lived in AppState with no test: which reports are
// asked for and when, what a report that fails or never arrives leaves behind, the account's
// copies coming down, and how goals and drinks are saved, merged and deleted.

/// The phone's files for the three stores: what was saved last, and how many times.
@MainActor
final class FakeCatalogFiles: CoachReportStorage, ChallengeStorage, DrinkTypeStorage {
    var reports: [CoachReport] = []
    var challenges: [Challenge] = []
    var drinkTypes: [DrinkType] = []
    var saves = 0
    func saveCoachReports(_ reports: [CoachReport]) { self.reports = reports; saves += 1 }
    func saveChallenges(_ challenges: [Challenge]) { self.challenges = challenges; saves += 1 }
    func saveCustomDrinkTypes(_ types: [DrinkType]) { drinkTypes = types; saves += 1 }
}

/// The report backend: records each request, answers the polls from `ready`.
@MainActor
final class FakeCoachService: CoachService {
    var requests: [(id: String, data: [String: Any])] = []
    var ready: [String: String] = [:]
    var requestError: Error?
    func requestCoachReport(reportId: String, data: [String: Any]) async throws {
        if let requestError { throw requestError }
        requests.append((reportId, data))
    }
    func fetchCoachReport(reportId: String) async -> String? { ready[reportId] }
}

@MainActor
final class FakeDrinkLookup: DrinkLookupService {
    var queries: [String] = []
    var answer = DrinkLookupResult(name: "Negroni", volumeMl: 90, abv: 24, calories: 200, minutes: 30,
                                   category: "spirits", quantity: 1)
    func lookupDrink(query: String) async throws -> (result: DrinkLookupResult, remaining: Int?) {
        queries.append(query)
        return (answer, 4)
    }
}

/// The coach's notifications, kept instead of reaching iOS.
@MainActor
final class FakeCoachReminders: CoachReminders {
    var scheduled = 0
    var ready: [(ReportType, String)] = []
    func scheduleRecurring() { scheduled += 1 }
    func reportReady(_ type: ReportType, periodLabel: String) { ready.append((type, periodLabel)) }
}

/// Waits for the store's background work, up to two seconds.
@MainActor
private func eventually(_ condition: () -> Bool) async {
    for _ in 0..<400 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

// MARK: - Coach

@MainActor
struct CoachStoreTests {
    final class World {
        var nights: [NightEvent] = []
        var entries: [DrinkEntry] = []
        var food: [FoodEntry] = []
        var water: [WaterEntry] = []
        var profile = UserProfile()
        var uid: String? = "me"
        var errors: [String] = []
        var deleted: [String] = []

        /// The night's logs, as `NightStore.log(for:)` gives them.
        func log(_ night: NightEvent) -> NightLog {
            NightLog(event: night, entries: entries.filter { $0.eventId == night.id },
                     water: water.filter { $0.eventId == night.id },
                     food: food.filter { $0.eventId == night.id })
        }
    }

    let files = FakeCatalogFiles()
    let service = FakeCoachService()
    let world = World()
    let reminders = FakeCoachReminders()

    init() { world.profile.aiReportsEnabled = true }

    func coach(pollDelay: Duration = .milliseconds(1)) -> CoachStore {
        let world = world
        return CoachStore(storage: files, service: service, sources: CoachSources(
            nights: { world.nights }, log: { world.log($0) },
            drinkTypes: { DrinkType.presets }, profile: { world.profile }, uid: { world.uid },
            failed: { world.errors.append($0) },
            deleted: { world.deleted.append($0) }
        ), reminders: reminders, pollDelay: pollDelay)
    }

    /// Noon on a day of December 2026, on this phone's calendar.
    static func day(_ day: Int, month: Int = 12, hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// An ended night of the signed-in account, with one beer.
    func night(_ id: String, on start: Date) {
        world.nights.append(NightEvent(id: id, userId: "me", name: nil, startTime: start,
                                       endTime: start.addingTimeInterval(3 * 3600), drivingMode: false,
                                       bacLimit: nil, notes: nil, aiReport: nil, createdAt: start))
        world.entries.append(DrinkEntry(id: "e-\(id)", eventId: id, drinkTypeId: "beer",
                                        timestamp: start.addingTimeInterval(600), quantity: 1))
    }

    /// Wednesday 16 December 2026: last week is ISO week 50, last month November.
    let now = Self.day(16)

    @Test func autoReportsNeedTheSwitchAndAnAccount() {
        night("n1", on: Self.day(9, hour: 21))
        world.profile.aiReportsEnabled = false
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        world.profile.aiReportsEnabled = true
        world.uid = nil
        store.checkAndGenerateAutoReports(now: now)
        #expect(store.coachReports.isEmpty)
        #expect(service.requests.isEmpty)
    }

    @Test func lastWeeksNightsGetAWeeklyReportOnce() async {
        night("n1", on: Self.day(9, hour: 21))
        service.ready["weekly-2026-W50"] = "A steady week."
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        #expect(store.coachReports.map(\.id) == ["weekly-2026-W50"])
        #expect(store.coachReports.first?.report == nil)
        await eventually { store.coachReports.first?.report != nil }
        #expect(service.requests.map(\.id) == ["weekly-2026-W50"])
        #expect(service.requests.first?.data["type"] as? String == "weekly")
        #expect(service.requests.first?.data["request_data"] != nil)
        #expect(store.coachReports.first?.report == "A steady week.")
        #expect(files.reports.first?.report == "A steady week.")
        #expect(reminders.ready.map(\.0) == [.weekly])
        #expect(store.generatingCoachReportIds.isEmpty)
        store.checkAndGenerateAutoReports(now: now)
        #expect(service.requests.count == 1)
    }

    /// A weekly and a monthly asked for together are both shown as being written, and the
    /// first one in does not clear the other.
    @Test func twoReportsBeingWrittenAtOnceStayWritingUntilEachIsIn() async {
        night("n1", on: Self.day(9, hour: 21))
        night("n2", on: Self.day(20, month: 11, hour: 21))
        let store = coach(pollDelay: .milliseconds(40))
        store.checkAndGenerateAutoReports(now: now)
        await eventually { store.generatingCoachReportIds.count == 2 }
        #expect(store.generatingCoachReportIds == ["weekly-2026-W50", "monthly-2026-11"])
        service.ready["weekly-2026-W50"] = "A steady week."
        await eventually { !store.generatingCoachReportIds.contains("weekly-2026-W50") }
        #expect(store.generatingCoachReportIds == ["monthly-2026-11"])
        service.ready["monthly-2026-11"] = "November in review."
        await eventually { store.generatingCoachReportIds.isEmpty }
        #expect(store.coachReports.allSatisfy { $0.report != nil })
    }

    @Test func lastMonthsNightsGetAMonthlyReport() async {
        night("n1", on: Self.day(20, month: 11, hour: 21))
        service.ready["monthly-2026-11"] = "November in review."
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        await eventually { store.coachReports.first?.report != nil }
        #expect(service.requests.map(\.id) == ["monthly-2026-11"])
        #expect(store.coachReports.first?.type == .monthly)
        #expect(reminders.ready.map(\.0) == [.monthly])
        #expect(reminders.ready.first?.1 == "November 2026")
    }

    @Test func theRemindersAreAskedForThroughTheStore() {
        coach().scheduleReminders()
        #expect(reminders.scheduled == 1)
        #expect(reminders.ready.isEmpty)
    }

    @Test func noNightsNoReport() {
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        #expect(store.coachReports.isEmpty)
    }

    /// The coach reads the night's peak as the night shows it, with its food: a meal before
    /// the beers lowers the peak in the report as it does on the night and its summary.
    @Test func theReportsPeakIsTheNightsPeakWithItsFood() async throws {
        let start = Self.day(9, hour: 21)
        night("n1", on: start)
        world.entries += (1...3).map {
            DrinkEntry(id: "more-\($0)", eventId: "n1", drinkTypeId: "beer",
                       timestamp: start.addingTimeInterval(600 + Double($0) * 900), quantity: 1)
        }
        world.food = [FoodEntry(id: "meal", eventId: "n1", type: .fullMeal, timestamp: start)]
        let log = world.log(world.nights[0])
        let withFood = NightStats.peakBAC(log, drinkTypes: DrinkType.presets, profile: world.profile)
        let drinksOnly = NightStats.peakBAC(NightLog(event: log.event, entries: log.entries, water: [], food: []),
                                            drinkTypes: DrinkType.presets, profile: world.profile)
        #expect(withFood > 0)
        #expect(withFood < drinksOnly)

        coach().checkAndGenerateAutoReports(now: now)
        await eventually { !service.requests.isEmpty }
        let data = try #require(service.requests.first?.data["request_data"] as? [String: Any])
        #expect(data["peakBac"] as? Double == withFood)
        #expect(data["avgBacPerNight"] as? Double == withFood)
    }

    /// A named night with `drinks`, ten minutes apart, and `glasses` of water.
    private func night(_ name: String, on start: Date, drinks: [String], glasses: Int = 0, limit: Double? = nil) {
        night(name, on: start)
        world.nights[world.nights.count - 1].name = name
        world.nights[world.nights.count - 1].drivingMode = limit != nil
        world.nights[world.nights.count - 1].bacLimit = limit
        world.entries.removeAll { $0.eventId == name }
        world.entries += drinks.enumerated().map { index, drink in
            DrinkEntry(id: "\(name)-\(index)", eventId: name, drinkTypeId: drink,
                       timestamp: start.addingTimeInterval(Double(index + 1) * 600), quantity: 1)
        }
        world.water += (0..<glasses).map {
            WaterEntry(id: "\(name)-w\($0)", eventId: name, timestamp: start.addingTimeInterval(Double($0) * 900), volumeMl: 250)
        }
    }

    /// What the report asked for in `type` was sent.
    private func sentData(_ type: String) async throws -> [String: Any] {
        coach().checkAndGenerateAutoReports(now: now)
        await eventually { service.requests.contains { $0.data["type"] as? String == type } }
        let request = try #require(service.requests.first { $0.data["type"] as? String == type })
        return try #require(request.data["request_data"] as? [String: Any])
    }

    @Test func aWeeksReportSendsItsTotals() async throws {
        world.profile.heightCm = 180
        world.profile.weightKg = 81
        night("Quiet", on: Self.day(9, hour: 19), drinks: ["beer"], glasses: 3)
        night("Long", on: Self.day(11, hour: 19), drinks: ["beer", "beer", "tequila"], glasses: 1, limit: 0.01)
        // The week before and this one stay out.
        night("Before", on: Self.day(5, hour: 19), drinks: ["beer"])
        night("After", on: Self.day(14, hour: 19), drinks: ["beer"])
        let data = try await sentData("weekly")
        #expect(data["nightCount"] as? Int == 2)
        #expect(data["weekStart"] as? String == "Dec 7")
        #expect(data["weekEnd"] as? String == "Dec 13")
        #expect(data["totalWater"] as? Int == 4)
        #expect(data["drivingNights"] as? Int == 1)
        #expect(data["drivingExceededBACLimit"] as? Int == 1)
        #expect(data["peakBacNight"] as? String == "Long")
        #expect(data["highestAlcoholNight"] as? String == "Long")
        #expect(data["bestBehaviorType"] as? String == "hydration")
        #expect(data["bestBehaviorNight"] as? String == "Quiet")
        #expect(data["bestBehaviorDetail"] as? String == "3 glasses of water")
        #expect(data["userBMI"] as? String == "25.0")
    }

    @Test func aWeekWithoutWaterPraisesItsLowestPeak() async throws {
        night("Quiet", on: Self.day(9, hour: 19), drinks: ["beer"])
        night("Long", on: Self.day(11, hour: 19), drinks: ["beer", "beer", "tequila"])
        let data = try await sentData("weekly")
        #expect(data["bestBehaviorType"] as? String == "pace")
        #expect(data["bestBehaviorNight"] as? String == "Quiet")
    }

    @Test func aMonthsReportSendsItsWeeksAndHabits() async throws {
        night("October", on: Self.day(10, month: 10, hour: 19), drinks: ["beer"])
        night("First", on: Self.day(3, month: 11, hour: 19), drinks: ["beer"])
        // Two nights that began the same day leave 28 sober days of 30.
        night("Lunch", on: Self.day(20, month: 11, hour: 13), drinks: ["beer", "tequila"])
        night("Dinner", on: Self.day(20, month: 11, hour: 19), drinks: ["red-wine", "mezcal"])
        let data = try await sentData("monthly")
        #expect(data["monthName"] as? String == "November")
        #expect(data["year"] as? String == "2026")
        #expect(data["nightCount"] as? Int == 3)
        #expect(data["prevMonthNightCount"] as? Int == 1)
        #expect(data["soberDays"] as? Int == 28)
        #expect(data["bestMonthNight"] as? String == "First")
        // Every drink of these three-hour nights is in the first half.
        #expect(data["signatureMove"] as? String == "front_loads")
        let weeks = try #require(data["weekBreakdowns"] as? [[String: Any]])
        #expect(weeks.map { $0["nights"] as? Int } == [1, 0, 2, 0, 0])
        #expect(weeks[1]["peakBac"] as? Double == 0)
    }

    @Test func aReportThatNeverArrivesIsMarkedFailed() async {
        night("n1", on: Self.day(9, hour: 21))
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        await eventually { !store.failedCoachReportIds.isEmpty }
        #expect(store.failedCoachReportIds == ["weekly-2026-W50"])
        #expect(store.coachReports.map(\.id) == ["weekly-2026-W50"])
        #expect(store.generatingCoachReportIds.isEmpty)
        #expect(reminders.ready.isEmpty)
    }

    @Test func aRequestThatFailsSaysWhyAndIsMarkedFailed() async {
        night("n1", on: Self.day(9, hour: 21))
        service.requestError = NSError(domain: "FirebaseManager", code: 0,
                                       userInfo: [NSLocalizedDescriptionKey: "Offline."])
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        await eventually { !store.failedCoachReportIds.isEmpty }
        #expect(store.failedCoachReportIds == ["weekly-2026-W50"])
        #expect(world.errors.count == 1)
    }

    @Test func aComparisonNeedsTheSwitch() {
        night("a", on: Self.day(9, hour: 21))
        night("b", on: Self.day(12, hour: 21))
        world.profile.aiReportsEnabled = false
        let store = coach()
        store.generateComparisonReport(eventA: world.nights[0], eventB: world.nights[1])
        #expect(world.errors == ["Enable AI reports in Settings to share your night data with Anthropic."])
        #expect(store.coachReports.isEmpty)
    }

    @Test func aComparisonOfTwoNights() async {
        night("a", on: Self.day(9, hour: 21))
        night("b", on: Self.day(12, hour: 21))
        service.ready["comparison-a-b"] = "B was gentler."
        let store = coach()
        store.generateComparisonReport(eventA: world.nights[0], eventB: world.nights[1])
        await eventually { store.coachReports.first?.report != nil }
        #expect(service.requests.first?.data["type"] as? String == "comparison")
        #expect(store.coachReports.first?.eventAId == "a")
        #expect(store.coachReports.first?.eventBId == "b")
        #expect(store.coachReports.first?.report == "B was gentler.")
        // Only weekly and monthly reports send a notification.
        #expect(reminders.ready.isEmpty)
        store.generateComparisonReport(eventA: world.nights[0], eventB: world.nights[1])
        #expect(service.requests.count == 1)
    }

    @Test func retryAsksAgain() async {
        night("n1", on: Self.day(9, hour: 21))
        let store = coach()
        store.checkAndGenerateAutoReports(now: now)
        await eventually { !store.failedCoachReportIds.isEmpty }
        service.ready["weekly-2026-W50"] = "Second time lucky."
        store.retryCoachReport(id: "weekly-2026-W50")
        #expect(store.failedCoachReportIds.isEmpty)
        await eventually { store.coachReports.first?.report != nil }
        #expect(service.requests.count == 2)
        #expect(store.coachReports.count == 1)
        #expect(store.coachReports.first?.report == "Second time lucky.")
    }

    static func report(_ id: String, _ type: ReportType, text: String?, created: Date) -> CoachReport {
        CoachReport(id: id, type: type, periodStart: created, periodEnd: created, report: text, createdAt: created)
    }

    @Test func deletingTellsTheAccountCancellingDoesNot() {
        let store = coach()
        store.coachReports = [Self.report("w1", .weekly, text: "x", created: now),
                              Self.report("w2", .weekly, text: nil, created: now)]
        store.generatingCoachReportIds = ["w2"]
        store.deleteCoachReport(id: "w1")
        #expect(world.deleted == ["w1"])
        store.cancelCoachReport(id: "w2")
        #expect(world.deleted == ["w1"])
        #expect(store.coachReports.isEmpty)
        #expect(files.reports.isEmpty)
        #expect(files.saves == 2)
        #expect(store.generatingCoachReportIds.isEmpty)
    }

    @Test func theAccountsReportsAddAndFillInButNeverOverwrite() {
        let store = coach()
        store.coachReports = [Self.report("w1", .weekly, text: nil, created: now),
                              Self.report("w2", .weekly, text: "mine", created: now)]
        store.mergeCloud([Self.report("w1", .weekly, text: "filled", created: now),
                          Self.report("w2", .weekly, text: "theirs", created: now),
                          Self.report("m1", .monthly, text: "new", created: now)])
        #expect(store.coachReports.map(\.id) == ["w1", "w2", "m1"])
        #expect(store.coachReports.map(\.report) == ["filled", "mine", "new"])
        #expect(files.reports.map(\.report) == ["filled", "mine", "new"])
    }

    @Test func theLatestReportOfEachKind() {
        let store = coach()
        store.coachReports = [Self.report("w1", .weekly, text: "x", created: Self.day(1)),
                              Self.report("w2", .weekly, text: "x", created: Self.day(8)),
                              Self.report("m1", .monthly, text: "x", created: Self.day(2))]
        #expect(store.latestWeeklyReport?.id == "w2")
        #expect(store.latestMonthlyReport?.id == "m1")
    }
}

/// The notifications iOS is handed: the ids, texts and times the coach has always used.
@MainActor
struct SystemCoachRemindersTests {
    final class Added { var requests: [UNNotificationRequest] = [] }

    @Test func theRecurringRemindersRepeatOnMondayAndTheFirst() throws {
        let added = Added()
        SystemCoachReminders(add: { added.requests.append($0) }).scheduleRecurring()
        #expect(added.requests.map(\.identifier) == ["siptrack.coach-weekly-reminder", "siptrack.coach-monthly-reminder"])
        let weekly = try #require(added.requests.first?.trigger as? UNCalendarNotificationTrigger)
        let monthly = try #require(added.requests.last?.trigger as? UNCalendarNotificationTrigger)
        #expect(weekly.repeats && monthly.repeats)
        #expect(weekly.dateComponents == DateComponents(hour: 9, minute: 0, weekday: 2))
        #expect(monthly.dateComponents == DateComponents(day: 1, hour: 9, minute: 30))
        #expect(added.requests.map(\.content.title) == ["Weekly Report Ready", "Monthly Review Ready"])
        #expect(added.requests.first?.content.body == "Your weekly health analysis is available in Coach.")
        #expect(added.requests.last?.content.body == "Your monthly health review is available in Coach.")
        #expect(added.requests.allSatisfy { $0.content.sound == .default })
    }

    @Test func aReportThatIsInIsAnnouncedASecondLater() throws {
        let added = Added()
        let reminders = SystemCoachReminders(add: { added.requests.append($0) })
        reminders.reportReady(.weekly, periodLabel: "Dec 7, 2026")
        reminders.reportReady(.monthly, periodLabel: "November 2026")
        reminders.reportReady(.comparison, periodLabel: "ignored")
        #expect(added.requests.count == 2)
        #expect(added.requests.allSatisfy { $0.identifier.hasPrefix("siptrack.coach-") })
        #expect(added.requests.first?.content.body == "Dec 7, 2026 — your AI health analysis is ready in Coach.")
        #expect(added.requests.last?.content.title == "Monthly Review Ready")
        #expect(added.requests.last?.content.body == "November 2026 — your monthly AI health review is ready.")
        let trigger = try #require(added.requests.first?.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(trigger.timeInterval == 1 && !trigger.repeats)
    }
}

// MARK: - Goals

@MainActor
struct ChallengesStoreTests {
    let files = FakeCatalogFiles()

    static func goal(_ id: String) -> Challenge {
        let now = Date()
        return Challenge(id: id, type: .maxDrinksPerNight, target: 4, startDate: now,
                         endDate: now.addingTimeInterval(86400), createdAt: now, completed: false)
    }

    @Test func addingAndDeletingSaveAndTellTheAccount() {
        let store = ChallengesStore(storage: files)
        var added: [String] = [], deleted: [String] = []
        store.onAdd = { added.append($0.id) }
        store.onDelete = { deleted.append($0) }
        store.add(Self.goal("g1"))
        store.add(Self.goal("g2"))
        store.delete("g1")
        #expect(store.challenges.map(\.id) == ["g2"])
        #expect(files.challenges.map(\.id) == ["g2"])
        #expect(added == ["g1", "g2"])
        #expect(deleted == ["g1"])
    }

    @Test func theAccountsGoalsOnlyAddTheOnesThisPhoneLacks() {
        let store = ChallengesStore(storage: files)
        store.challenges = [Self.goal("g1")]
        store.mergeCloud([Self.goal("g1"), Self.goal("g2")])
        #expect(store.challenges.map(\.id) == ["g1", "g2"])
        #expect(files.saves == 1)
        store.mergeCloud([Self.goal("g2")])
        #expect(files.saves == 1)
    }
}

// MARK: - Drinks

@MainActor
struct DrinkCatalogStoreTests {
    let files = FakeCatalogFiles()
    let lookup = FakeDrinkLookup()

    static func drink(_ id: String, _ name: String, preset: Bool = false) -> DrinkType {
        var type = DrinkType.presets[0]
        type.id = id
        type.name = name
        type.isPreset = preset
        return type
    }

    @Test func theCatalogIsThePresetsWithTheUsersOwn() {
        let store = DrinkCatalogStore(storage: files, lookup: lookup)
        store.customDrinkTypes = [Self.drink("house-red", "House Red"), Self.drink("beer", "My Beer", preset: true)]
        #expect(store.allDrinkTypes.count == DrinkType.presets.count + 1)
        #expect(store.allDrinkTypes.first { $0.id == "beer" }?.name == "My Beer")
        #expect(store.allDrinkTypes.contains { $0.id == "house-red" })
    }

    @Test func savingAddsANewDrinkAndReplacesAnEditedOneInPlace() {
        let store = DrinkCatalogStore(storage: files, lookup: lookup)
        var pushed: [String] = []
        store.onSave = { pushed.append($0.name) }
        store.save(Self.drink("a", "A"))
        store.save(Self.drink("b", "B"))
        store.save(Self.drink("a", "A2"))
        #expect(store.customDrinkTypes.map(\.name) == ["A2", "B"])
        #expect(files.drinkTypes.map(\.name) == ["A2", "B"])
        #expect(pushed == ["A", "B", "A2"])
    }

    @Test func deletingSavesAndTellsTheAccount() {
        let store = DrinkCatalogStore(storage: files, lookup: lookup)
        var deleted: [String] = []
        store.onDelete = { deleted.append($0) }
        store.customDrinkTypes = [Self.drink("a", "A"), Self.drink("b", "B")]
        store.delete("a")
        #expect(store.customDrinkTypes.map(\.id) == ["b"])
        #expect(files.drinkTypes.map(\.id) == ["b"])
        #expect(deleted == ["a"])
    }

    @Test func theAccountsDrinksReplaceThisPhonesPresetsFirst() {
        let store = DrinkCatalogStore(storage: files, lookup: lookup)
        store.customDrinkTypes = [Self.drink("old", "Old")]
        store.mergeCloud([])
        #expect(store.customDrinkTypes.map(\.id) == ["old"])
        #expect(files.saves == 0)
        store.mergeCloud([Self.drink("mine", "Mine"), Self.drink("beer", "Edited beer", preset: true)])
        #expect(store.customDrinkTypes.map(\.id) == ["beer", "mine"])
        #expect(files.saves == 1)
    }

    @Test func aDrinkAlreadyInTheCatalogIsCopiedWithoutALookup() async throws {
        let store = DrinkCatalogStore(storage: files, lookup: lookup)
        store.customDrinkTypes = [Self.drink("house-red", "House Red")]
        #expect(store.localMatch(for: "house red")?.id == "house-red")
        let (result, remaining) = try await store.lookup("negroni")
        #expect(result.name == "Negroni")
        #expect(remaining == 4)
        #expect(lookup.queries == ["negroni"])
    }
}
