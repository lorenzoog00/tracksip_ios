import Foundation
import Observation

/// Where the coach reports are kept on this phone.
@MainActor
protocol CoachReportStorage: AnyObject {
    func saveCoachReports(_ reports: [CoachReport])
}

extension DataStore: CoachReportStorage {}

/// What the coach reads from the rest of the app, which `AppLifecycle` connects (the nights,
/// each night's logs, the profile, the account), and what it sets off there: the error shown
/// for a report that failed, and a deletion reaching the account.
@MainActor
struct CoachSources {
    var nights: () -> [NightEvent]
    /// The night's own drinks, water and food (`NightStore.log(for:)`).
    var log: (NightEvent) -> NightLog
    var drinkTypes: () -> [DrinkType]
    var profile: () -> UserProfile
    var uid: () -> String?
    var failed: (String) -> Void
    var deleted: (String) -> Void
}

/// The coach reports: last week's and last month's, asked for once they are due, the
/// comparison of two nights, and what a report that fails or never arrives leaves behind.
/// Built and loaded by `AppLifecycle`.
@MainActor
@Observable
final class CoachStore {
    var coachReports: [CoachReport] = []
    /// The reports being written now: a weekly and a monthly can be at once.
    var generatingCoachReportIds: Set<String> = []
    var failedCoachReportIds: Set<String> = []

    @ObservationIgnored private let storage: any CoachReportStorage
    @ObservationIgnored private let service: any CoachService
    @ObservationIgnored private let sources: CoachSources
    /// The weekly and monthly reminders, and the notification for a report that is in.
    @ObservationIgnored private let reminders: any CoachReminders
    /// Between two polls for a report the model is still writing.
    @ObservationIgnored private let pollDelay: Duration

    init(storage: any CoachReportStorage, service: any CoachService, sources: CoachSources,
         reminders: any CoachReminders, pollDelay: Duration = .seconds(3)) {
        self.storage = storage
        self.service = service
        self.sources = sources
        self.reminders = reminders
        self.pollDelay = pollDelay
    }

    private var events: [NightEvent] { sources.nights() }
    private var allDrinkTypes: [DrinkType] { sources.drinkTypes() }
    private var userProfile: UserProfile { sources.profile() }
    private var currentUserId: String? { sources.uid() }
    private var showsCalories: Bool { userProfile.showCalories }

    /// The top of the night's curve, food and stomach included: the peak the night shows.
    private func peak(_ log: NightLog) -> BACDataPoint? {
        NightStats.peak(NightStats.timeline(log, drinkTypes: allDrinkTypes, profile: userProfile))
    }

    var latestWeeklyReport: CoachReport? {
        coachReports.filter { $0.type == .weekly }.max(by: { $0.createdAt < $1.createdAt })
    }

    var latestMonthlyReport: CoachReport? {
        coachReports.filter { $0.type == .monthly }.max(by: { $0.createdAt < $1.createdAt })
    }

    // MARK: - Asking for reports

    /// At each launch, once the phone's files are read.
    func scheduleReminders() { reminders.scheduleRecurring() }

    /// Last week's and last month's reports, each once, when that period had a night.
    func checkAndGenerateAutoReports(now: Date = Date()) {
        let cal = Calendar(identifier: .iso8601)
        guard let lastWeek = cal.date(byAdding: .weekOfYear, value: -1, to: now),
              let lastMonth = cal.date(byAdding: .month, value: -1, to: now) else { return }
        generateWeeklyReport(for: lastWeek)
        generateMonthlyReport(for: lastMonth)
    }

    /// Whether a report can be asked for: AI reports are on, someone is signed in, and it is
    /// not in the list yet, written or not.
    private func canAsk(for reportId: String) -> Bool {
        userProfile.aiReportsEnabled == true && currentUserId != nil
            && !coachReports.contains { $0.id == reportId }
    }

    /// The report of the week `date` is in.
    private func generateWeeklyReport(for date: Date) {
        let cal = Calendar(identifier: .iso8601)
        let week = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        guard let year = week.yearForWeekOfYear, let number = week.weekOfYear,
              let weekStart = cal.date(from: week),
              let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) else { return }
        let reportId = "weekly-\(year)-W\(String(format: "%02d", number))"
        guard canAsk(for: reportId) else { return }
        let data = buildWeeklyData(from: weekStart, to: weekEnd)
        guard !data.isEmpty else { return }

        let fmt = AppDates.formatter(dateStyle: .medium, timeStyle: .none)
        let label = fmt.string(from: weekStart)
        let report = CoachReport(id: reportId, type: .weekly, periodStart: weekStart, periodEnd: weekEnd, createdAt: Date())
        request(report, data: data, extra: ["week_start_label": label, "week_end_label": fmt.string(from: weekEnd)]) { [reminders] in
            reminders.reportReady(.weekly, periodLabel: label)
        }
    }

    /// The report of the month `date` is in.
    private func generateMonthlyReport(for date: Date) {
        let cal = Calendar(identifier: .iso8601)
        let month = cal.dateComponents([.year, .month], from: date)
        guard let year = month.year, let number = month.month,
              let monthStart = cal.date(from: month),
              let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) else { return }
        let reportId = "monthly-\(year)-\(String(format: "%02d", number))"
        guard canAsk(for: reportId) else { return }
        let data = buildMonthlyData(from: monthStart, to: monthEnd)
        guard !data.isEmpty else { return }

        let label = AppDates.formatter("MMMM yyyy").string(from: monthStart)
        let report = CoachReport(id: reportId, type: .monthly, periodStart: monthStart, periodEnd: monthEnd, createdAt: Date())
        request(report, data: data) { [reminders] in reminders.reportReady(.monthly, periodLabel: label) }
    }

    func generateComparisonReport(eventA: NightEvent, eventB: NightEvent) {
        guard userProfile.aiReportsEnabled == true else {
            sources.failed(String(localized: "Enable AI reports in Settings to share your night data with Anthropic."))
            return
        }
        let reportId = "comparison-\(eventA.id)-\(eventB.id)"
        guard canAsk(for: reportId) else { return }

        let aData = buildEventSummaryData(event: eventA)
        let bData = buildEventSummaryData(event: eventB)
        guard !aData.isEmpty, !bData.isEmpty else { return }

        var data = personData(calendar: .current)
        data["eventA"] = aData
        data["eventB"] = bData
        let report = CoachReport(
            id: reportId, type: .comparison,
            periodStart: min(eventA.startTime, eventB.startTime),
            periodEnd: max(eventA.endTime ?? eventA.startTime, eventB.endTime ?? eventB.startTime),
            createdAt: Date(), eventAId: eventA.id, eventBId: eventB.id
        )
        request(report, data: data, extra: ["event_a_id": eventA.id, "event_b_id": eventB.id])
    }

    /// Lists `report` as still to be written, asks for it with `data`, waits for the model to
    /// write it, and keeps it. `extra`: what only its type sends. `ready`: once it is in.
    private func request(_ report: CoachReport, data: [String: Any], extra: [String: Any] = [:],
                         ready: @escaping () -> Void = {}) {
        coachReports.append(report)
        let reportId = report.id
        var payload: [String: Any] = [
            "type": report.type.rawValue,
            "period_start": report.periodStart.timeIntervalSince1970 * 1000,
            "period_end": report.periodEnd.timeIntervalSince1970 * 1000,
            "created_at": report.createdAt.timeIntervalSince1970 * 1000,
            "status": "pending",
            "request_data": data
        ]
        payload.merge(extra) { _, new in new }
        Task {
            generatingCoachReportIds.insert(reportId)
            failedCoachReportIds.remove(reportId)
            defer { generatingCoachReportIds.remove(reportId) }
            do {
                try await service.requestCoachReport(reportId: reportId, data: payload)
                let report = await pollCoachReport(id: reportId)
                if let report, let idx = coachReports.firstIndex(where: { $0.id == reportId }) {
                    coachReports[idx].report = report
                    storage.saveCoachReports(coachReports)
                    ready()
                } else {
                    failedCoachReportIds.insert(reportId)
                }
            } catch {
                sources.failed(friendlyAuthError(error))
                failedCoachReportIds.insert(reportId)
            }
        }
    }

    func retryCoachReport(id: String) {
        guard let report = coachReports.first(where: { $0.id == id }) else { return }
        coachReports.removeAll { $0.id == id }
        failedCoachReportIds.remove(id)
        switch report.type {
        case .weekly:
            generateWeeklyReport(for: report.periodStart)
        case .monthly:
            generateMonthlyReport(for: report.periodStart)
        case .comparison:
            guard let aId = report.eventAId, let bId = report.eventBId,
                  let eventA = events.first(where: { $0.id == aId }),
                  let eventB = events.first(where: { $0.id == bId }) else { return }
            generateComparisonReport(eventA: eventA, eventB: eventB)
        }
    }

    private func pollCoachReport(id: String) async -> String? {
        for _ in 0..<15 {
            try? await Task.sleep(for: pollDelay)
            if let report = await service.fetchCoachReport(reportId: id) {
                return report
            }
        }
        #if DEBUG
        print("❌ Coach report timeout: \(id)")
        #endif
        return nil
    }

    // MARK: - Deleting and the account's copies

    func deleteCoachReport(id: String) {
        coachReports.removeAll { $0.id == id }
        storage.saveCoachReports(coachReports)
        sources.deleted(id)
    }

    func cancelCoachReport(id: String) {
        coachReports.removeAll { $0.id == id }
        storage.saveCoachReports(coachReports)
        generatingCoachReportIds.remove(id)
    }

    /// Reports this phone lacks are added; a report still being written here takes the
    /// account's text. One already written here keeps its own.
    func mergeCloud(_ reports: [CoachReport]) {
        let localCoachIds = Set(coachReports.map { $0.id })
        let newCoach = reports.filter { !localCoachIds.contains($0.id) }
        if !newCoach.isEmpty {
            coachReports.append(contentsOf: newCoach)
            storage.saveCoachReports(coachReports)
        }
        for cloud in reports {
            if let report = cloud.report,
               let idx = coachReports.firstIndex(where: { $0.id == cloud.id }),
               coachReports[idx].report == nil {
                coachReports[idx].report = report
                storage.saveCoachReports(coachReports)
            }
        }
    }

    // MARK: - What a report is asked with

    /// A night of a period with its peak, which is worked out once.
    private struct RatedNight {
        let log: NightLog
        let peakBAC: Double
        var name: String { log.event.displayName }
    }

    /// The account's finished nights that started in the period.
    private func finishedNights(from start: Date, to end: Date) -> [NightEvent] {
        events.filter {
            $0.endTime != nil && $0.userId == currentUserId && $0.startTime >= start && $0.startTime < end
        }
    }

    private func rated(_ nights: [NightEvent]) -> [RatedNight] {
        nights.map(sources.log).map { RatedNight(log: $0, peakBAC: peak($0)?.bac ?? 0) }
    }

    /// The night with alcohol whose peak was the lowest.
    private func lowestPeak(_ nights: [RatedNight]) -> RatedNight? {
        nights.filter { $0.peakBAC > 0 }.min { $0.peakBAC < $1.peakBAC }
    }

    /// Who the report is for: sex, weight and, once given, age by the year of `calendar`.
    private func personData(calendar: Calendar) -> [String: Any] {
        var d: [String: Any] = ["userSex": userProfile.sex.rawValue, "userWeightKg": userProfile.weightKg]
        if let birthYear = userProfile.birthYear {
            d["userAge"] = calendar.component(.year, from: Date()) - birthYear
        }
        return d
    }

    /// What a week's and a month's report both send: the person, with height and BMI, and the
    /// totals of the nights.
    private func periodData(_ nights: [RatedNight], calendar: Calendar) -> [String: Any] {
        var peakBac = 0.0
        var peakBacNight = ""
        for night in nights where night.peakBAC > peakBac {
            peakBac = night.peakBAC
            peakBacNight = night.name
        }
        let driving = nights.filter(\.log.event.drivingMode)

        var d = personData(calendar: calendar)
        if let h = userProfile.heightCm {
            d["userHeightCm"] = h
            d["userBMI"] = String(format: "%.1f", userProfile.weightKg / ((h / 100) * (h / 100)))
        }
        d["nightCount"] = nights.count
        d["peakBac"] = peakBac
        d["peakBacNight"] = peakBacNight
        d["avgBacPerNight"] = nights.reduce(0.0) { $0 + $1.peakBAC } / Double(nights.count)
        // One entry is one logged glass.
        d["totalWater"] = nights.reduce(0) { $0 + $1.log.water.count }
        d["drivingNights"] = driving.count
        d["drivingExceededBACLimit"] = driving.filter { $0.peakBAC > ($0.log.event.bacLimit ?? 0.08) }.count
        if showsCalories {
            d["totalCalories"] = nights.reduce(0.0) { $0 + NightStats.totalCalories($1.log.entries, drinkTypes: allDrinkTypes) }
        }
        d.merge(ReportAlcoholDose(entries: nights.flatMap(\.log.entries), drinkTypes: allDrinkTypes).fields()) { _, new in new }
        return d
    }

    private func buildWeeklyData(from weekStart: Date, to weekEnd: Date) -> [String: Any] {
        let cal = Calendar(identifier: .iso8601)
        let nights = rated(finishedNights(from: weekStart, to: weekEnd))
        guard !nights.isEmpty else { return [:] }

        var highestAlcoholNight = ""
        var highestAlcoholGrams = 0.0
        var bestHydrationNight = ""
        var bestHydrationCount = 0
        for night in nights {
            let grams = ReportAlcoholDose(entries: night.log.entries, drinkTypes: allDrinkTypes).grams
            if grams > highestAlcoholGrams {
                highestAlcoholGrams = grams
                highestAlcoholNight = night.name
            }
            if night.log.water.count > bestHydrationCount {
                bestHydrationCount = night.log.water.count
                bestHydrationNight = night.name
            }
        }

        let best: (type: String, night: String, detail: String)
        if bestHydrationCount >= 2 {
            best = ("hydration", bestHydrationNight, "\(bestHydrationCount) glasses of water")
        } else if let lowest = lowestPeak(nights) {
            best = ("pace", lowest.name, BACFormat.text(lowest.peakBAC) + " peak BAC")
        } else {
            best = ("none", "", "")
        }

        let dateFmt = AppDates.formatter("MMM d")
        var d = periodData(nights, calendar: cal)
        d["weekStart"] = dateFmt.string(from: weekStart)
        d["weekEnd"] = dateFmt.string(from: cal.date(byAdding: .day, value: -1, to: weekEnd) ?? weekEnd)
        d["highestAlcoholNight"] = highestAlcoholNight
        d["bestBehaviorType"] = best.type
        d["bestBehaviorNight"] = best.night
        d["bestBehaviorDetail"] = best.detail
        return d
    }

    private func buildMonthlyData(from monthStart: Date, to monthEnd: Date) -> [String: Any] {
        let cal = Calendar.current
        let nights = rated(finishedNights(from: monthStart, to: monthEnd))
        guard !nights.isEmpty else { return [:] }

        var frontLoadedNights = 0
        var lateDrinkNights = 0
        var mixingNights = 0
        for night in nights {
            let event = night.log.event
            let entries = night.log.entries

            // Front-loading measures alcohol mass in the first half of the night.
            let dose = ReportAlcoholDose(entries: entries, drinkTypes: allDrinkTypes)
            if let end = event.endTime, end > event.startTime, dose.grams > 0, dose.missingServings == 0 {
                let midPoint = event.startTime.addingTimeInterval(end.timeIntervalSince(event.startTime) / 2)
                if dose.grams(upTo: midPoint) / dose.grams > 0.6 { frontLoadedNights += 1 }
            }

            // Late drinker detection (last drink between midnight and 5am)
            if let last = entries.map(\.timestamp).max(), cal.component(.hour, from: last) < 5 {
                lateDrinkNights += 1
            }

            // Mixing detection (beer/wine AND spirits/agave in same night)
            let categories = Set(entries.compactMap { entry in
                allDrinkTypes.first { $0.id == entry.drinkTypeId }?.drinkCategory
            })
            if !categories.isDisjoint(with: ["beer", "wine"]), !categories.isDisjoint(with: ["spirits", "agave"]) {
                mixingNights += 1
            }
        }

        let signatureMove: String
        if frontLoadedNights > nights.count / 2 { signatureMove = "front_loads" }
        else if lateDrinkNights > nights.count / 2 { signatureMove = "late_drinker" }
        else if mixingNights > nights.count / 2 { signatureMove = "mixes_drinks" }
        else { signatureMove = "none" }

        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let nightDates = Set(nights.map { cal.startOfDay(for: $0.log.event.startTime) })

        var weekBreakdowns: [[String: Any]] = []
        var weekStart = monthStart
        while weekStart < monthEnd {
            let weekEnd = min(cal.date(byAdding: .day, value: 7, to: weekStart) ?? monthEnd, monthEnd)
            let week = nights.filter { $0.log.event.startTime >= weekStart && $0.log.event.startTime < weekEnd }
            let weekDose = ReportAlcoholDose(entries: week.flatMap(\.log.entries), drinkTypes: allDrinkTypes)
            weekBreakdowns.append(["nights": week.count, "standardDrinks": weekDose.standardDrinks,
                                   "missingServings": weekDose.missingServings,
                                   "peakBac": week.map(\.peakBAC).max() ?? 0])
            weekStart = weekEnd
        }

        let prevMonthStart = cal.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let yearFmt = DateFormatter()
        yearFmt.dateFormat = "yyyy"

        var d = periodData(nights, calendar: cal)
        d["monthName"] = AppDates.formatter("MMMM").string(from: monthStart)
        d["year"] = yearFmt.string(from: monthStart)
        d["soberDays"] = daysInMonth - nightDates.count
        d["prevMonthNightCount"] = finishedNights(from: prevMonthStart, to: monthStart).count
        d["weekBreakdowns"] = weekBreakdowns
        d["signatureMove"] = signatureMove
        d["bestMonthNight"] = lowestPeak(nights)?.name ?? ""
        return d
    }

    private func buildEventSummaryData(event: NightEvent) -> [String: Any] {
        guard let endTime = event.endTime else { return [:] }
        let log = sources.log(event)
        let evEntries = log.entries
        guard !evEntries.isEmpty else { return [:] }
        let evWater = log.water
        let dose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)

        let peakPoint  = peak(log)
        let peakBAC    = peakPoint?.bac ?? 0
        let peakBacTime = peakPoint.map { NightReview.time($0.date) } ?? ""
        let durationMinutes = Int(event.duration / 60)
        let cals = NightStats.totalCalories(evEntries, drinkTypes: allDrinkTypes)

        var result: [String: Any] = [
            "name": event.displayName,
            "durationMinutes": durationMinutes,
            "peakBac": peakBAC,
            "peakBacTime": peakBacTime,
            "waterMl": evWater.reduce(0) { $0 + $1.volumeMl },
        ]
        if showsCalories { result["totalCalories"] = cals }
        result.merge(dose.fields(start: event.startTime, end: endTime)) { _, new in new }
        if event.drivingMode {
            result["drivingMode"] = true
            result["drivedAboveLimit"] = peakBAC > (event.bacLimit ?? 0.08)
        }
        return result
    }
}
