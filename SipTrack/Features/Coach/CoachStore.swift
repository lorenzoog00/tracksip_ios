import Foundation
import Observation

/// Where the coach reports are kept on this phone.
@MainActor
protocol CoachReportStorage: AnyObject {
    func saveCoachReports(_ reports: [CoachReport])
}

extension DataStore: CoachReportStorage {}

/// What the coach reads from the rest of the app, which `AppState` still owns (the nights,
/// their logs, the profile, the account), and what it sets off there: the notification for a
/// report that is in, the error shown for one that failed, and a deletion reaching the account.
@MainActor
struct CoachSources {
    var nights: () -> [NightEvent]
    var entries: () -> [DrinkEntry]
    var water: () -> [WaterEntry]
    var drinkTypes: () -> [DrinkType]
    var profile: () -> UserProfile
    var uid: () -> String?
    var reportReady: (ReportType, _ periodLabel: String) -> Void
    var failed: (String) -> Void
    var deleted: (String) -> Void
}

/// The coach reports: last week's and last month's, asked for once they are due, the
/// comparison of two nights, and what a report that fails or never arrives leaves behind.
/// Moved out of `AppState`, which still forwards the reports for Nights.
@MainActor
@Observable
final class CoachStore {
    var coachReports: [CoachReport] = []
    var generatingCoachReportId: String?
    var failedCoachReportIds: Set<String> = []

    @ObservationIgnored private let storage: any CoachReportStorage
    @ObservationIgnored private let service: any CoachService
    @ObservationIgnored private let sources: CoachSources
    /// Between two polls for a report the model is still writing.
    @ObservationIgnored private let pollDelay: Duration

    init(storage: any CoachReportStorage, service: any CoachService, sources: CoachSources,
         pollDelay: Duration = .seconds(3)) {
        self.storage = storage
        self.service = service
        self.sources = sources
        self.pollDelay = pollDelay
    }

    private var events: [NightEvent] { sources.nights() }
    private var entries: [DrinkEntry] { sources.entries() }
    private var waterEntries: [WaterEntry] { sources.water() }
    private var allDrinkTypes: [DrinkType] { sources.drinkTypes() }
    private var userProfile: UserProfile { sources.profile() }
    private var currentUserId: String? { sources.uid() }
    private var showsCalories: Bool { userProfile.showCalories }

    private func totalCalories(for eventId: String) -> Double {
        NightStats.totalCalories(entries.filter { $0.eventId == eventId }, drinkTypes: allDrinkTypes)
    }

    var latestWeeklyReport: CoachReport? {
        coachReports.filter { $0.type == .weekly }.max(by: { $0.createdAt < $1.createdAt })
    }

    var latestMonthlyReport: CoachReport? {
        coachReports.filter { $0.type == .monthly }.max(by: { $0.createdAt < $1.createdAt })
    }

    // MARK: - Asking for reports

    /// Last week's and last month's reports, each once, when that period had a night.
    func checkAndGenerateAutoReports(now: Date = Date()) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)

        guard let prevWeekDate = cal.date(byAdding: .weekOfYear, value: -1, to: now) else { return }
        let weekId = weeklyReportId(for: prevWeekDate)
        if !coachReports.contains(where: { $0.id == weekId }) {
            guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: prevWeekDate)),
                  let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) else { return }
            let hasNights = events.contains { $0.endTime != nil && $0.startTime >= weekStart && $0.startTime < weekEnd }
            if hasNights { generateWeeklyReport(for: prevWeekDate) }
        }

        guard let prevMonth = cal.date(byAdding: .month, value: -1, to: now) else { return }
        let y = cal.component(.year, from: prevMonth)
        let m = cal.component(.month, from: prevMonth)
        let monthId = "monthly-\(y)-\(String(format: "%02d", m))"
        if !coachReports.contains(where: { $0.id == monthId }) {
            let comps = DateComponents(year: y, month: m, day: 1)
            guard let monthStart = cal.date(from: comps),
                  let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) else { return }
            let hasNights  = events.contains { $0.endTime != nil && $0.startTime >= monthStart && $0.startTime < monthEnd }
            if hasNights { generateMonthlyReport(year: y, month: m) }
        }
    }

    private func weeklyReportId(for date: Date) -> String {
        let cal = Calendar(identifier: .iso8601)
        let year = cal.component(.yearForWeekOfYear, from: date)
        let week = cal.component(.weekOfYear, from: date)
        return "weekly-\(year)-W\(String(format: "%02d", week))"
    }

    private func generateWeeklyReport(for refDate: Date = Date()) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        guard let weekStart = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: refDate)),
              let weekEnd   = cal.date(byAdding: .day, value: 7, to: weekStart) else { return }
        let reportId  = weeklyReportId(for: refDate)

        guard !coachReports.contains(where: { $0.id == reportId }) else { return }

        let data = buildWeeklyData(from: weekStart, to: weekEnd)
        guard !data.isEmpty else { return }

        let fmt = AppDates.formatter(dateStyle: .medium, timeStyle: .none)
        coachReports.append(CoachReport(
            id: reportId, type: .weekly,
            periodStart: weekStart, periodEnd: weekEnd,
            report: nil, createdAt: now
        ))
        var payload: [String: Any] = [
            "type": "weekly",
            "period_start": weekStart.timeIntervalSince1970 * 1000,
            "period_end":   weekEnd.timeIntervalSince1970 * 1000,
            "created_at":   now.timeIntervalSince1970 * 1000,
            "status": "pending",
            "request_data": data
        ]
        payload["week_start_label"] = fmt.string(from: weekStart)
        payload["week_end_label"]   = fmt.string(from: weekEnd)
        let label = payload["week_start_label"] as? String ?? "this week"
        request(reportId, payload: payload) { [sources] in sources.reportReady(.weekly, label) }
    }

    private func generateMonthlyReport(year: Int? = nil, month: Int? = nil) {
        guard userProfile.aiReportsEnabled == true else { return }
        guard currentUserId != nil else { return }
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        guard let prevMonth = cal.date(byAdding: .month, value: -1, to: now) else { return }
        let y = year  ?? cal.component(.year,  from: prevMonth)
        let m = month ?? cal.component(.month, from: prevMonth)
        let reportId = "monthly-\(y)-\(String(format: "%02d", m))"

        guard !coachReports.contains(where: { $0.id == reportId }) else { return }

        let comps = DateComponents(year: y, month: m, day: 1)
        guard let monthStart = cal.date(from: comps),
              let monthEnd   = cal.date(byAdding: .month, value: 1, to: monthStart) else { return }

        let data = buildMonthlyData(from: monthStart, to: monthEnd)
        guard !data.isEmpty else { return }

        coachReports.append(CoachReport(
            id: reportId, type: .monthly,
            periodStart: monthStart, periodEnd: monthEnd,
            report: nil, createdAt: now
        ))
        let payload: [String: Any] = [
            "type": "monthly",
            "period_start": monthStart.timeIntervalSince1970 * 1000,
            "period_end":   monthEnd.timeIntervalSince1970 * 1000,
            "created_at":   now.timeIntervalSince1970 * 1000,
            "status": "pending",
            "request_data": data
        ]
        let label = AppDates.formatter("MMMM yyyy").string(from: monthStart)
        request(reportId, payload: payload) { [sources] in sources.reportReady(.monthly, label) }
    }

    func generateComparisonReport(eventA: NightEvent, eventB: NightEvent) {
        guard userProfile.aiReportsEnabled == true else {
            sources.failed("Enable AI reports in Settings to share your night data with Anthropic.")
            return
        }
        guard currentUserId != nil else { return }
        let now = Date()
        let reportId = "comparison-\(eventA.id)-\(eventB.id)"

        if coachReports.contains(where: { $0.id == reportId }) { return }

        let aData = buildEventSummaryData(event: eventA)
        let bData = buildEventSummaryData(event: eventB)
        guard !aData.isEmpty, !bData.isEmpty else { return }

        let currentYear = Calendar.current.component(.year, from: now)
        var userData: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
        ]
        if let birthYear = userProfile.birthYear { userData["userAge"] = currentYear - birthYear }

        let placeholder = CoachReport(
            id: reportId, type: .comparison,
            periodStart: min(eventA.startTime, eventB.startTime),
            periodEnd: max(eventA.endTime ?? eventA.startTime, eventB.endTime ?? eventB.startTime),
            report: nil, createdAt: now,
            eventAId: eventA.id, eventBId: eventB.id
        )
        coachReports.append(placeholder)

        var requestData = userData
        requestData["eventA"] = aData
        requestData["eventB"] = bData
        let payload: [String: Any] = [
            "type": "comparison",
            "period_start": placeholder.periodStart.timeIntervalSince1970 * 1000,
            "period_end":   placeholder.periodEnd.timeIntervalSince1970 * 1000,
            "created_at":   now.timeIntervalSince1970 * 1000,
            "event_a_id": eventA.id,
            "event_b_id": eventB.id,
            "status": "pending",
            "request_data": requestData
        ]
        request(reportId, payload: payload)
    }

    /// Asks for the report, waits for the model to write it, and keeps it. `ready`: once it is in.
    private func request(_ reportId: String, payload: [String: Any], ready: @escaping () -> Void = {}) {
        Task {
            generatingCoachReportId = reportId
            failedCoachReportIds.remove(reportId)
            defer { generatingCoachReportId = nil }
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
            let cal = Calendar(identifier: .iso8601)
            let y = cal.component(.year,  from: report.periodStart)
            let m = cal.component(.month, from: report.periodStart)
            generateMonthlyReport(year: y, month: m)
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
        if generatingCoachReportId == id { generatingCoachReportId = nil }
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

    private func buildWeeklyData(from weekStart: Date, to weekEnd: Date) -> [String: Any] {
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        let weekNights = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= weekStart && $0.startTime < weekEnd
        }
        guard !weekNights.isEmpty else { return [:] }

        var totalCals = 0.0; var totalWater = 0
        var peakBac = 0.0; var peakBacNight = ""
        var bacValues: [Double] = []
        var highestAlcoholNight = ""; var highestAlcoholGrams = 0.0
        var drivingNights = 0; var drivingExceeded = 0
        var bestHydrationNight = ""; var bestHydrationCount = 0 // one WaterEntry == one logged glass
        var bestBACNight = ""; var bestBACValue = Double.infinity

        for event in weekNights {
            let evEntries = entries.filter { $0.eventId == event.id }
            let evWater   = waterEntries.filter { $0.eventId == event.id }
            let nightDose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)
            totalCals   += totalCalories(for: event.id)
            totalWater  += evWater.count

            let timeline = BACCalculator.bacTimeline(
                entries: evEntries,
                drinkTypes: allDrinkTypes,
                profile: userProfile,
                eventStart: event.startTime
            )
            let nightPeak = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
            bacValues.append(nightPeak)
            if nightPeak > peakBac { peakBac = nightPeak; peakBacNight = event.displayName }

            if nightDose.grams > highestAlcoholGrams {
                highestAlcoholGrams = nightDose.grams
                highestAlcoholNight = event.displayName
            }

            if evWater.count > bestHydrationCount {
                bestHydrationCount = evWater.count
                bestHydrationNight = event.displayName
            }
            if nightPeak > 0 && nightPeak < bestBACValue {
                bestBACValue = nightPeak
                bestBACNight = event.displayName
            }

            if event.drivingMode {
                drivingNights += 1
                if nightPeak > (event.bacLimit ?? 0.08) { drivingExceeded += 1 }
            }
        }

        let bestBehaviorType: String
        let bestBehaviorNight: String
        let bestBehaviorDetail: String
        if bestHydrationCount >= 2 {
            bestBehaviorType = "hydration"
            bestBehaviorNight = bestHydrationNight
            bestBehaviorDetail = "\(bestHydrationCount) glasses of water"
        } else if !bestBACNight.isEmpty {
            bestBehaviorType = "pace"
            bestBehaviorNight = bestBACNight
            bestBehaviorDetail = String(format: "%.3f peak BAC", bestBACValue)
        } else {
            bestBehaviorType = "none"
            bestBehaviorNight = ""
            bestBehaviorDetail = ""
        }

        let avgBac = bacValues.isEmpty ? 0.0 : bacValues.reduce(0, +) / Double(bacValues.count)
        let dateFmt = AppDates.formatter("MMM d")
        let currentYear = cal.component(.year, from: now)

        let weekEntries = weekNights.flatMap { event in entries.filter { $0.eventId == event.id } }
        let dose = ReportAlcoholDose(entries: weekEntries, drinkTypes: allDrinkTypes)

        var d: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "weekStart": dateFmt.string(from: weekStart),
            "weekEnd":   dateFmt.string(from: cal.date(byAdding: .day, value: -1, to: weekEnd) ?? weekEnd),
            "nightCount": weekNights.count,
            "peakBac": peakBac,
            "peakBacNight": peakBacNight,
            "avgBacPerNight": avgBac,
            "totalWater": totalWater,
            "highestAlcoholNight": highestAlcoholNight,
            "bestBehaviorType": bestBehaviorType,
            "bestBehaviorNight": bestBehaviorNight,
            "bestBehaviorDetail": bestBehaviorDetail,
            "drivingNights": drivingNights,
            "drivingExceededBACLimit": drivingExceeded,
        ]
        if showsCalories { d["totalCalories"] = totalCals }
        d.merge(dose.fields()) { _, new in new }
        if let birthYear = userProfile.birthYear { d["userAge"] = currentYear - birthYear }
        if let h = userProfile.heightCm {
            d["userHeightCm"] = h
            d["userBMI"] = String(format: "%.1f", userProfile.weightKg / ((h / 100) * (h / 100)))
        }
        return d
    }

    private func buildMonthlyData(from monthStart: Date, to monthEnd: Date) -> [String: Any] {
        let cal = Calendar.current
        let monthNights = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= monthStart && $0.startTime < monthEnd
        }
        guard !monthNights.isEmpty else { return [:] }

        var totalCals = 0.0; var totalWater = 0
        var peakBac = 0.0; var peakBacNight = ""
        var bacValues: [Double] = []
        var nightDates = Set<Date>()
        var drivingNights = 0; var drivingExceeded = 0
        var bestMonthBACNight = ""; var bestMonthBACValue = Double.infinity
        var frontLoadedNights = 0; var lateDrinkNights = 0; var mixingNights = 0

        for event in monthNights {
            let evEntries = entries.filter { $0.eventId == event.id }
            let evWater   = waterEntries.filter { $0.eventId == event.id }
            let nightDose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)
            totalCals   += totalCalories(for: event.id)
            totalWater  += evWater.count
            nightDates.insert(cal.startOfDay(for: event.startTime))

            let timeline = BACCalculator.bacTimeline(
                entries: evEntries,
                drinkTypes: allDrinkTypes,
                profile: userProfile,
                eventStart: event.startTime
            )
            let nightPeak = timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0
            bacValues.append(nightPeak)
            if nightPeak > peakBac { peakBac = nightPeak; peakBacNight = event.displayName }

            // Best night (lowest non-zero peak BAC)
            if nightPeak > 0 && nightPeak < bestMonthBACValue {
                bestMonthBACValue = nightPeak
                bestMonthBACNight = event.displayName
            }

            // Front-loading measures alcohol mass in the first half of the night.
            if let evEnd = event.endTime {
                let duration = evEnd.timeIntervalSince(event.startTime)
                if duration > 0 {
                    let midPoint = event.startTime.addingTimeInterval(duration / 2)
                    if nightDose.grams > 0, nightDose.missingServings == 0,
                       nightDose.grams(upTo: midPoint) / nightDose.grams > 0.6 {
                        frontLoadedNights += 1
                    }
                }
            }

            // Late drinker detection (last drink between midnight and 5am)
            if let lastEntry = evEntries.max(by: { $0.timestamp < $1.timestamp }) {
                let hour = Calendar.current.component(.hour, from: lastEntry.timestamp)
                if hour < 5 { lateDrinkNights += 1 }
            }

            // Mixing detection (beer/wine AND spirits/agave in same night)
            var hasBeerWine = false; var hasSpirits = false
            for entry in evEntries {
                if let dt = allDrinkTypes.first(where: { $0.id == entry.drinkTypeId }) {
                    let cat = dt.drinkCategory
                    if cat == "beer" || cat == "wine" { hasBeerWine = true }
                    if cat == "spirits" || cat == "agave" { hasSpirits = true }
                }
            }
            if hasBeerWine && hasSpirits { mixingNights += 1 }

            if event.drivingMode {
                drivingNights += 1
                if nightPeak > (event.bacLimit ?? 0.08) { drivingExceeded += 1 }
            }
        }

        let nightCountM = monthNights.count
        let signatureMove: String
        if frontLoadedNights > nightCountM / 2 { signatureMove = "front_loads" }
        else if lateDrinkNights > nightCountM / 2 { signatureMove = "late_drinker" }
        else if mixingNights > nightCountM / 2 { signatureMove = "mixes_drinks" }
        else { signatureMove = "none" }

        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let soberDays = daysInMonth - nightDates.count
        let avgBac = bacValues.isEmpty ? 0.0 : bacValues.reduce(0, +) / Double(bacValues.count)

        var weekBreakdowns: [[String: Any]] = []
        var weekStart = monthStart
        while weekStart < monthEnd {
            let weekEnd = min(cal.date(byAdding: .day, value: 7, to: weekStart) ?? monthEnd, monthEnd)
            let wNights = monthNights.filter { $0.startTime >= weekStart && $0.startTime < weekEnd }
            let wEntries = wNights.flatMap { night in entries.filter { $0.eventId == night.id } }
            let weekDose = ReportAlcoholDose(entries: wEntries, drinkTypes: allDrinkTypes)
            let wPeakBac = wNights.reduce(0.0) { (acc, event) -> Double in
                let evEntries = entries.filter { $0.eventId == event.id }
                let timeline = BACCalculator.bacTimeline(
                    entries: evEntries, drinkTypes: allDrinkTypes,
                    profile: userProfile, eventStart: event.startTime
                )
                return max(acc, timeline.max(by: { $0.bac < $1.bac })?.bac ?? 0)
            }
            weekBreakdowns.append(["nights": wNights.count, "standardDrinks": weekDose.standardDrinks,
                                   "missingServings": weekDose.missingServings, "peakBac": wPeakBac])
            weekStart = weekEnd
        }

        let prevMonthStart = cal.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let prevMonthNightCount = events.filter {
            $0.endTime != nil && $0.userId == currentUserId
            && $0.startTime >= prevMonthStart && $0.startTime < monthStart
        }.count

        let monthFmt = AppDates.formatter("MMMM")
        let yearFmt  = DateFormatter(); yearFmt.dateFormat  = "yyyy"
        let currentYear = cal.component(.year, from: Date())

        let monthEntries = monthNights.flatMap { event in entries.filter { $0.eventId == event.id } }
        let dose = ReportAlcoholDose(entries: monthEntries, drinkTypes: allDrinkTypes)

        var d: [String: Any] = [
            "userSex": userProfile.sex.rawValue,
            "userWeightKg": userProfile.weightKg,
            "monthName": monthFmt.string(from: monthStart),
            "year": yearFmt.string(from: monthStart),
            "nightCount": monthNights.count,
            "peakBac": peakBac,
            "peakBacNight": peakBacNight,
            "avgBacPerNight": avgBac,
            "totalWater": totalWater,
            "soberDays": soberDays,
            "prevMonthNightCount": prevMonthNightCount,
            "weekBreakdowns": weekBreakdowns,
            "signatureMove": signatureMove,
            "bestMonthNight": bestMonthBACNight,
            "drivingNights": drivingNights,
            "drivingExceededBACLimit": drivingExceeded,
        ]
        if showsCalories { d["totalCalories"] = totalCals }
        d.merge(dose.fields()) { _, new in new }
        if let birthYear = userProfile.birthYear { d["userAge"] = currentYear - birthYear }
        if let h = userProfile.heightCm {
            d["userHeightCm"] = h
            d["userBMI"] = String(format: "%.1f", userProfile.weightKg / ((h / 100) * (h / 100)))
        }
        return d
    }

    private func buildEventSummaryData(event: NightEvent) -> [String: Any] {
        guard let endTime = event.endTime else { return [:] }
        let evEntries = entries.filter { $0.eventId == event.id }
        guard !evEntries.isEmpty else { return [:] }
        let evWater = waterEntries.filter { $0.eventId == event.id }
        let dose = ReportAlcoholDose(entries: evEntries, drinkTypes: allDrinkTypes)

        let timeline = BACCalculator.bacTimeline(
            entries: evEntries, drinkTypes: allDrinkTypes,
            profile: userProfile, eventStart: event.startTime
        )
        let peakPoint  = timeline.max(by: { $0.bac < $1.bac })
        let peakBAC    = peakPoint?.bac ?? 0
        let peakBacTime: String = {
            guard let date = peakPoint?.date else { return "" }
            let f = DateFormatter(); f.timeStyle = .short
            return f.string(from: date)
        }()
        let durationMinutes = Int(event.duration / 60)
        let cals = totalCalories(for: event.id)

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
