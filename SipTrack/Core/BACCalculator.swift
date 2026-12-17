import Foundation

enum BACStatus { case green, amber, red }

struct BACDataPoint: Identifiable {
    let id = UUID()
    let date: Date
    let bac: Double
}

// What removing one drink does to the night, read off the model with and without
// it. "After" is the night as if the drink was never logged, so a drink that made
// the one before it count as gulped takes that gulp with it.
nonisolated struct BACRemovalImpact: Equatable, Sendable {
    let nowBefore: Double
    let nowAfter: Double
    let peakAheadBefore: Double
    let peakAheadAfter: Double
    /// Highest BAC from the night's start up to now, without the drink.
    let peakSoFarAfter: Double

    /// Confirmation text. The peak line only shows while BAC is still heading up,
    /// which is when a just-logged drink matters more ahead than now.
    var message: String {
        var lines = [String(format: "BAC now: %.3f → %.3f", nowBefore, nowAfter)]
        if peakAheadBefore - nowBefore >= 0.001 {
            lines.append(String(format: "Peak ahead: %.3f → %.3f", peakAheadBefore, peakAheadAfter))
        }
        return lines.joined(separator: "\n")
    }
}

// BAC model for SipTrack.
//
// Architecture: one-compartment model solved by forward numeric integration
// (`integrateBAC`, 1-min steps). Widmark distribution with Watson/Forrest
// individualisation of `r`; gender-corrected first-pass metabolism; per-drink
// first-order gut absorption whose rate constant `kA` depends on beverage
// strength (`absorptionRateEmpty(abv:)`, calibrated to Mitchell 2014 Tmax/Cmax:
// spirits 36 / wine 54 / beer 60 min) and is slowed further by food. Each drink
// owns its own absorption curve with `T` = effective drinking duration.
//
// Elimination is **Michaelis–Menten** (not zero-order): rate = Vmax·C/(Km+C),
// with Km = 0.004 g/100mL and Vmax back-calibrated from the published β so the
// M-M rate equals β at the reference 0.08 (`vmax(beta:)`). This reproduces the
// near-linear descending limb at high BAC and the slower, longer tail below
// ~0.02 g/100mL where ADH is no longer saturated (Wilkinson 1977; Jones BCP;
// Toxics 2023). Each step adds newly-absorbed alcohol and subtracts M-M
// elimination on the *current* blood level.
//
// "Gulp detection" (rapid-pace deviation): when a follow-up drink arrives
// inside the previous drink's expected drinking time, the previous drink is
// treated as **instantly fully absorbed Widmark** instead of first-order. This
// is a deliberate UX choice — pharmacologically the correct response would be
// to shrink T toward zero (Mitchell 2014 shows Tmax 36 min spirits → 62 min
// beer, Norberg/Sjögren find 77% of social drinkers absorb in <60 min), but
// users intuit BAC as "alcohol I drank = BAC I have" and read the slow first-
// order curve as a broken meter. Documented in detail in
// .planning/research/BAC-ACCURACY-RESEARCH.md §9.
//
// Numbers traced to: Searle 2015 (PMC4361698), JAAPL 2017, Jones 1996 / 2010,
// Frezza NEJM 1990, Bissinger 2020 (PMC7518982), Maskell 2022, Norberg 2003,
// Mitchell 2014 (acer.12355), Sjögren 1996, Plawecki 2008.
// See LearnScreen (in-app) and .planning/research/BAC-ACCURACY-RESEARCH.md.

struct BACCalculator {

    // MARK: - Model constants

    private static let ethanolDensityGPerMl = 0.789
    private static let standardDrinkGrams   = 14.0   // US NIAAA

    // Sex-specific elimination β in BAC %/hour (g/100mL/h).
    // Forensic mean 0.0155 ± 0.0029 (JAAPL 2017); split per Bissinger 2020.
    private static let betaMale    = 0.0138
    private static let betaFemale  = 0.0157
    private static let betaNeutral = 0.0148

    // Blood water fraction used to convert TBW → distribution factor r (Searle 2015).
    private static let bloodWaterFraction = 0.806

    // First-order absorption rate constant (1/hour) and first-pass metabolism fraction
    // by stomach state. kA half-life = ln(2)/kA · 60 minutes.
    // Sources: Jones 1996 (FPM), Jones 2010 (kA ranges), Frezza NEJM 1990.
    private struct StomachKinetics {
        let kAPerHour: Double
        let firstPassFraction: Double
    }
    private static func kinetics(for state: StomachState) -> StomachKinetics {
        switch state {
        case .empty:    return .init(kAPerHour: 6.0, firstPassFraction: 0.00) // t½ ≈ 7 min
        case .snack:    return .init(kAPerHour: 3.0, firstPassFraction: 0.10) // t½ ≈ 14 min
        case .fullMeal: return .init(kAPerHour: 1.5, firstPassFraction: 0.20) // t½ ≈ 28 min
        }
    }

    // Time over which a meal's effect on gastric emptying linearly decays back to empty.
    private static let stomachDecayMinutes = 150.0

    // Population coefficient of variation for combined Widmark output (Searle 2015).
    private static let bacCV = 0.20

    // MARK: - Michaelis–Menten elimination constants

    // Michaelis constant: BAC at which elimination runs at half Vmax. Human curve-fit
    // midpoint (Toxics 2023 0.02 g/L; pop-PK 0.038 g/L; Vestal in-vitro 0.06 g/L).
    static let michaelisKm = 0.004   // g/100mL (0.04 g/L)

    // BAC at which the published zero-order β was empirically measured (descending limb).
    private static let betaRefBAC = 0.08  // g/100mL

    // 1-minute integration step for the forward ODE solver.
    private static let integrationStepHours = 1.0 / 60.0

    // BAC below this (g/100mL) is treated as zero: M-M elimination decays asymptotically
    // and never reaches exactly 0, so without a floor the curve would never terminate and
    // "sober" reads would return ~1e-14. 0.0005 rounds to 0.000 at display precision and
    // is below endogenous BAC.
    static let bacFloor = 0.0005

    // MARK: - Elimination rate β

    static func eliminationRate(sex: Sex) -> Double {
        switch sex {
        case .male:           return betaMale
        case .female:         return betaFemale
        case .preferNotToSay: return betaNeutral
        }
    }

    static func eliminationRate(profile: UserProfile) -> Double {
        var beta = eliminationRate(sex: profile.sex)
        // Age modifier: β slows ~5% per decade after 60 (Vestal 1977; Forensic Sci Int 2014).
        if let age = profile.age, age > 60 {
            let decades = Double(age - 60) / 10.0
            beta *= max(0.75, 1.0 - 0.05 * decades)
        }
        return beta
    }

    // MARK: - Widmark distribution factor r

    static func widmarkR(sex: Sex) -> Double {
        switch sex {
        case .male:           return 0.68
        case .female:         return 0.55
        case .preferNotToSay: return 0.615
        }
    }

    // Watson 1980 total body water (litres).
    static func watsonTBW(weightKg: Double, heightCm: Double, age: Int, sex: Sex) -> Double {
        switch sex {
        case .female:
            return -2.097 + 0.1069 * heightCm + 0.2466 * weightKg
        case .male:
            return 2.447 - 0.09516 * Double(age) + 0.1074 * heightCm + 0.3362 * weightKg
        case .preferNotToSay:
            let f = -2.097 + 0.1069 * heightCm + 0.2466 * weightKg
            let m = 2.447 - 0.09516 * Double(age) + 0.1074 * heightCm + 0.3362 * weightKg
            return (f + m) / 2
        }
    }

    static func watsonR(weightKg: Double, heightCm: Double, age: Int, sex: Sex) -> Double {
        guard weightKg > 0 else { return widmarkR(sex: sex) }
        let tbw = watsonTBW(weightKg: weightKg, heightCm: heightCm, age: age, sex: sex)
        // r = TBW / (weight · blood-water-fraction). Maskell 2022 recommends TBW form.
        return max(0.50, min(0.85, tbw / (weightKg * bloodWaterFraction)))
    }

    // Forrest/Barbour BMI-based fallback when age is unknown. Linear fits to the
    // Forrest table reproduced in Searle 2015.
    static func forrestR(weightKg: Double, heightCm: Double, sex: Sex) -> Double {
        let hM = heightCm / 100
        guard hM > 0, weightKg > 0 else { return widmarkR(sex: sex) }
        let bmi = weightKg / (hM * hM)
        let r: Double
        switch sex {
        case .male:           r = 0.9215 - 0.00939 * bmi
        case .female:         r = 0.9362 - 0.01225 * bmi
        case .preferNotToSay: r = ((0.9215 - 0.00939 * bmi) + (0.9362 - 0.01225 * bmi)) / 2
        }
        return max(0.50, min(0.85, r))
    }

    static func profileR(profile: UserProfile) -> Double {
        if let h = profile.heightCm, h > 0 {
            if let age = profile.age, age > 0 {
                return watsonR(weightKg: profile.weightKg, heightCm: h, age: age, sex: profile.sex)
            }
            return forrestR(weightKg: profile.weightKg, heightCm: h, sex: profile.sex)
        }
        return widmarkR(sex: profile.sex)
    }

    // MARK: - Closed-form estimate (legacy API)

    // Single-shot Widmark estimate. Kept for callers that don't have per-drink data.
    static func estimateBAC(
        alcoholGrams: Double,
        weightKg: Double,
        sex: Sex,
        durationHours: Double,
        r: Double? = nil
    ) -> Double {
        guard weightKg > 0 else { return 0 }
        let rFactor = r ?? widmarkR(sex: sex)
        let bac = (alcoholGrams / (weightKg * 1000 * rFactor)) * 100
        return max(0, bac - eliminationRate(sex: sex) * durationHours)
    }

    // MARK: - Per-drink first-order absorption model

    // Fraction of a drink's dose that has been absorbed into the bloodstream Δt hours
    // after the user STARTED drinking it. Models a continuous infusion into the gut
    // over duration `T` (the drinking duration) followed by first-order gastric
    // emptying at rate `kA`. Reduces to the bolus form `1 − e^(−kA·Δt)` as T → 0.
    private static func absorbedFraction(deltaHours: Double, kA: Double, durationHours T: Double) -> Double {
        guard deltaHours > 0, kA > 0 else { return 0 }
        // Below ~1 second of duration: indistinguishable from a bolus.
        if T < 1.0 / 3600.0 { return 1.0 - exp(-kA * deltaHours) }
        let kT = kA * T
        if deltaHours < T {
            // Still drinking — linear input minus what's still in the gut.
            return max(0, deltaHours / T - (1.0 - exp(-kA * deltaHours)) / kT)
        }
        // Done drinking — residual gut empties exponentially.
        let residualAtFinish = (1.0 - exp(-kT)) / kT
        return 1.0 - residualAtFinish * exp(-kA * (deltaHours - T))
    }

    private static func bacAt(
        _ time: Date,
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        weightKg: Double,
        r: Double,
        beta: Double,
        sex: Sex,
        stomachState: StomachState,
        stomachStateTimestamp: Date,
        foodEntries: [FoodEntry]
    ) -> Double {
        let points = integrateBAC(
            entries: entries, drinkTypes: drinkTypes, weightKg: weightKg, r: r,
            beta: beta, sex: sex, stomachState: stomachState,
            stomachStateTimestamp: stomachStateTimestamp, foodEntries: foodEntries,
            until: time, sampleSeconds: 60
        )
        return points.last?.bac ?? 0
    }

    // MARK: - Forward integration

    // Per-drink static data prepared once before the integration loop.
    //
    // Gulp detection (rapid pace): if the next drink starts before this one's typical
    // drinking time elapses, the drink is "gulped" and treated as instantly fully
    // absorbed at its timestamp (absorbed = 1.0). Pharmacologically gulping accelerates
    // Cmax / shortens Tmax but does not bypass gut transit (Mitchell 2014; Sjögren 1996);
    // this instant-absorption is a deliberate UX choice so the live meter visibly spikes
    // when a fast-paced drink is logged. See research doc §9. Non-gulped drinks use the
    // concentration-dependent first-order absorption curve.
    private struct PreparedDrink {
        let startHours: Double      // hours after the first drink
        let dose: Double            // grams ethanol
        let fpm: Double             // first-pass fraction removed
        let kA: Double              // absorption constant (1/h), concentration + food adjusted
        let drinkingHours: Double   // T (0 if gulped)
        let gulped: Bool
    }

    // Marches the one-compartment BAC ODE forward in 1-minute steps from the first drink
    // to `until` (or until BAC≈0 after the last drink when `until` is nil). Each step adds
    // newly-absorbed alcohol (per-drink first-order absorption over duration T; gulp =
    // instant) and subtracts Michaelis–Menten elimination on the current blood level.
    // Returns samples every `sampleSeconds`. Replaces the closed-form `sum − β·t`.
    private static func integrateBAC(
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        weightKg: Double,
        r: Double,
        beta: Double,
        sex: Sex,
        stomachState: StomachState,
        stomachStateTimestamp: Date,
        foodEntries: [FoodEntry],
        until: Date?,
        sampleSeconds: TimeInterval = 300,
        excludingId: String? = nil
    ) -> [BACDataPoint] {
        guard weightKg > 0, r > 0 else { return [] }
        let sorted = entries.sorted { $0.timestamp < $1.timestamp }
        guard let firstTs = sorted.first?.timestamp else { return [] }

        // Female gastric ADH activity ≈ 25% lower than male → less first-pass metabolism
        // → higher peak BAC for same dose. (Frezza NEJM 1990.)
        let fpmSexMultiplier: Double
        switch sex {
        case .female:         fpmSexMultiplier = 0.75
        case .preferNotToSay: fpmSexMultiplier = 0.875
        case .male:           fpmSexMultiplier = 1.0
        }
        let emptyKA = kinetics(for: .empty).kAPerHour  // baseline for the food-slowing ratio

        var prepared: [PreparedDrink] = []
        for i in sorted.indices {
            let e   = sorted[i]
            // Excluded drink is dropped from the dose but stays in `sorted`, so the
            // previous drink's gulp detection (and the shared time origin) is unchanged.
            if e.id == excludingId { continue }
            let dt  = drinkTypes.first { $0.id == e.drinkTypeId }
            let vol = e.volumeOverrideMl ?? dt?.defaultVolumeMl ?? 0
            let abv = e.abvOverride ?? dt?.defaultAbv ?? 0
            let dose = calculateAlcohol(volumeMl: vol, abv: abv, quantity: e.quantity)
            guard dose > 0 else { continue }

            let factor = computeStomachFactor(
                at: e.timestamp, stomachState: stomachState,
                stomachStateTimestamp: stomachStateTimestamp, foodEntries: foodEntries
            )
            let fpm = min(0.40, factor.firstPassFraction * fpmSexMultiplier)
            // Concentration-based empty kA, slowed by food in proportion to the stomach
            // factor (1.0 empty → 0.25 full meal). Preserves food deceleration while
            // making absorption speed depend on beverage strength.
            let foodSlowing = factor.kAPerHour / emptyKA
            let kA = absorptionRateEmpty(abv: abv) * foodSlowing

            let perServing = Double(dt?.effectiveDrinkingMinutes ?? 15)
            var T = perServing * Double(max(1, e.quantity)) / 60.0
            var gulped = false
            if i + 1 < sorted.count {
                let gap = sorted[i + 1].timestamp.timeIntervalSince(e.timestamp) / 3600
                if gap >= 0, gap < T { T = 0; gulped = true }
            }
            prepared.append(PreparedDrink(
                startHours: e.timestamp.timeIntervalSince(firstTs) / 3600,
                dose: dose, fpm: fpm, kA: kA, drinkingHours: T, gulped: gulped
            ))
        }
        guard !prepared.isEmpty else { return [] }

        let vMax = vmax(beta: beta)
        let lastStart = prepared.map(\.startHours).max() ?? 0
        let untilHours = until.map { max(0, $0.timeIntervalSince(firstTs) / 3600) }
        let endHours = untilHours ?? (lastStart + 24)

        func absorbed(_ p: PreparedDrink, since: Double) -> Double {
            guard since > 0 else { return 0 }
            if p.gulped { return 1.0 }
            return absorbedFraction(deltaHours: since, kA: p.kA, durationHours: p.drinkingHours)
        }

        var c = 0.0
        var tH = 0.0
        let sampleH = sampleSeconds / 3600
        var nextSample = 0.0
        var out: [BACDataPoint] = []

        while tH <= endHours + 1e-9 {
            if tH + 1e-9 >= nextSample {
                let shown = c < bacFloor ? 0 : c
                out.append(BACDataPoint(date: firstTs.addingTimeInterval(tH * 3600), bac: shown))
                nextSample += sampleH
            }
            if let u = untilHours, tH + 1e-9 >= u { break }

            let tNext = tH + integrationStepHours
            var dCin = 0.0
            for p in prepared {
                let s1 = tNext - p.startHours
                guard s1 > 0 else { continue }
                let dA = max(0, absorbed(p, since: s1) - absorbed(p, since: tH - p.startHours))
                dCin += p.dose * (1 - p.fpm) * dA
            }
            dCin = dCin / (weightKg * 1000 * r) * 100
            let dCout = vMax * c / (michaelisKm + c) * integrationStepHours
            c = max(0, c + dCin - dCout)
            tH = tNext

            // Terminate once ALL alcohol is absorbed (no further input this step) AND the
            // blood has cleared below the floor. Gating on `dCin == 0` is essential: during
            // the rising limb `c` is briefly below the floor while still climbing, so a
            // floor-only test would truncate the curve at the first minute. M-M elimination
            // decays asymptotically and never reaches exactly 0, hence the floor.
            if dCin < 1e-9, c < bacFloor, tH > lastStart {
                out.append(BACDataPoint(date: firstTs.addingTimeInterval(tH * 3600), bac: 0))
                break
            }
        }
        // When `until` falls within the first integration step (drink just logged),
        // the loop exits before sampling the post-step `c`. Emit a trailing point so
        // the live BAC meter shows a nonzero value immediately rather than 0.
        if let u = untilHours, c > bacFloor, (out.last?.bac ?? 0) < bacFloor {
            out.append(BACDataPoint(date: firstTs.addingTimeInterval(u * 3600), bac: c))
        }
        return out
    }

    static func estimatePeakBAC(
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        weightKg: Double,
        sex: Sex,
        eventStart: Date,
        r: Double? = nil,
        beta: Double? = nil,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = []
    ) -> Double {
        guard !entries.isEmpty else { return 0 }
        let points = integrateBAC(
            entries: entries, drinkTypes: drinkTypes, weightKg: weightKg,
            r: r ?? widmarkR(sex: sex), beta: beta ?? eliminationRate(sex: sex), sex: sex,
            stomachState: stomachState,
            stomachStateTimestamp: stomachStateTimestamp ?? eventStart,
            foodEntries: foodEntries, until: nil, sampleSeconds: 300
        )
        return points.map(\.bac).max() ?? 0
    }

    static func bacTimeline(
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile,
        eventStart: Date,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = []
    ) -> [BACDataPoint] {
        guard !entries.isEmpty, profile.weightKg > 0 else { return [] }
        return integrateBAC(
            entries: entries, drinkTypes: drinkTypes,
            weightKg: profile.weightKg, r: profileR(profile: profile),
            beta: eliminationRate(profile: profile), sex: profile.sex,
            stomachState: stomachState,
            stomachStateTimestamp: stomachStateTimestamp ?? eventStart,
            foodEntries: foodEntries, until: nil, sampleSeconds: 300
        )
    }

    // What each drink actually adds to the night's curve: the largest gap between the
    // full curve and the same curve with that one drink removed. Uses the integrated
    // model, so strength-dependent absorption, gulp (a drink is finished once the next
    // is logged), first-pass metabolism and elimination all count — a shot and a beer
    // of equal grams no longer read the same. Keyed by DrinkEntry.id.
    static func drinkContributions(
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile,
        eventStart: Date,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = []
    ) -> [String: Double] {
        guard !entries.isEmpty, profile.weightKg > 0 else { return [:] }
        func curve(excluding id: String?) -> [Double] {
            integrateBAC(
                entries: entries, drinkTypes: drinkTypes,
                weightKg: profile.weightKg, r: profileR(profile: profile),
                beta: eliminationRate(profile: profile), sex: profile.sex,
                stomachState: stomachState,
                stomachStateTimestamp: stomachStateTimestamp ?? eventStart,
                foodEntries: foodEntries, until: nil, sampleSeconds: 60,
                excludingId: id
            ).map(\.bac)
        }
        let full = curve(excluding: nil)
        var out: [String: Double] = [:]
        for e in entries {
            let without = curve(excluding: e.id)
            var maxDelta = 0.0
            for (i, b) in full.enumerated() {
                maxDelta = max(maxDelta, b - (i < without.count ? without[i] : 0))
            }
            out[e.id] = maxDelta
        }
        return out
    }

    // Before/after numbers for removing one drink. Unlike `drinkContributions`, which
    // keeps the excluded drink for the previous drink's gulp detection, this drops it
    // from the list entirely: a mistaken drink was never drunk, so it never made the
    // one before it a gulp. BAC is recomputed from the list on every read, so this is
    // exactly what the meter shows once the entry is deleted.
    static func removalImpact(
        removing entryId: String,
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile,
        eventStart: Date,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = [],
        asOf now: Date = .now
    ) -> BACRemovalImpact {
        func read(_ list: [DrinkEntry]) -> (now: Double, peakAhead: Double, peakSoFar: Double) {
            let timeline = bacTimeline(
                entries: list, drinkTypes: drinkTypes, profile: profile, eventStart: eventStart,
                stomachState: stomachState, stomachStateTimestamp: stomachStateTimestamp,
                foodEntries: foodEntries
            )
            let nowBAC = currentBAC(
                entries: list, waterEntries: [], drinkTypes: drinkTypes, profile: profile,
                eventStart: eventStart, stomachState: stomachState,
                stomachStateTimestamp: stomachStateTimestamp, foodEntries: foodEntries, asOf: now
            )
            let peakSoFar = timeline.filter { $0.date <= now }.map(\.bac).reduce(nowBAC, max)
            return (nowBAC, futurePeakBAC(timeline, from: now, currentBAC: nowBAC), peakSoFar)
        }
        let before = read(entries)
        let after = read(entries.filter { $0.id != entryId })
        return BACRemovalImpact(
            nowBefore: before.now, nowAfter: after.now,
            peakAheadBefore: before.peakAhead, peakAheadAfter: after.peakAhead,
            peakSoFarAfter: after.peakSoFar
        )
    }

    // MARK: - Mean BAC

    static func meanBACForEvent(
        entries: [DrinkEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile,
        eventStart: Date,
        eventEnd: Date,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = []
    ) -> Double {
        guard !entries.isEmpty, eventEnd > eventStart else { return 0 }
        let points = integrateBAC(
            entries: entries, drinkTypes: drinkTypes,
            weightKg: profile.weightKg, r: profileR(profile: profile),
            beta: eliminationRate(profile: profile), sex: profile.sex,
            stomachState: stomachState,
            stomachStateTimestamp: stomachStateTimestamp ?? eventStart,
            foodEntries: foodEntries, until: eventEnd, sampleSeconds: 60
        )
        let inWindow = points.filter { $0.date >= eventStart && $0.date <= eventEnd }
        guard !inWindow.isEmpty else { return 0 }
        return inWindow.reduce(0.0) { $0 + $1.bac } / Double(inWindow.count)
    }

    // MARK: - Uncertainty band (population CV ≈ 20% per Searle 2015)

    static func uncertaintyBand(point: Double) -> (low: Double, high: Double) {
        guard point > 0 else { return (0, 0) }
        return (max(0, point * (1 - bacCV)), point * (1 + bacCV))
    }

    // MARK: - Alcohol content

    static func calculateAlcohol(volumeMl: Double, abv: Double, quantity: Int) -> Double {
        volumeMl * (abv / 100) * Double(quantity) * ethanolDensityGPerMl
    }

    static func standardDrinks(alcoholGrams: Double) -> Double {
        alcoholGrams / standardDrinkGrams
    }

    // MARK: - Time / Status helpers

    // Hours for BAC to fall from `from` to `to` under Michaelis–Menten elimination —
    // the closed-form integral of dC/dt = −Vmax·C/(Km+C). Assumes no further absorption
    // (same assumption as the old linear estimate, but the correct nonlinear curve). The
    // M-M tail makes this LONGER than the linear `ΔC/β` near sobriety — so "time until
    // safe/sober" no longer reads too short.
    static func hoursToReduceBAC(from c0: Double, to c1: Double, beta: Double) -> Double {
        guard c0 > c1, c1 > 0 else { return 0 }
        let vMax = vmax(beta: beta)
        guard vMax > 0 else { return 0 }
        return ((c0 - c1) + michaelisKm * Foundation.log(c0 / c1)) / vMax
    }

    // Time until "sober" (BAC falls to the display floor; true zero is an M-M asymptote).
    static func hoursToZeroBAC(_ bac: Double, sex: Sex = .preferNotToSay) -> Double {
        guard bac > bacFloor else { return 0 }
        return hoursToReduceBAC(from: bac, to: bacFloor, beta: eliminationRate(sex: sex))
    }

    static func hoursToZeroBAC(_ bac: Double, profile: UserProfile) -> Double {
        guard bac > bacFloor else { return 0 }
        return hoursToReduceBAC(from: bac, to: bacFloor, beta: eliminationRate(profile: profile))
    }

    static func getBACStatus(bac: Double, limit: Double) -> BACStatus {
        // Thresholded so a 0.00 zero-tolerance limit doesn't report red at BAC 0.
        let threshold = drivingThreshold(limit: limit)
        if bac >= threshold { return .red }
        if bac >= threshold * 0.8 { return .amber }
        return .green
    }

    // MARK: - Hydration (UI/coaching only — does NOT modify BAC)

    static func computeHydrationRatio(waterEntries: [WaterEntry], drinkCount: Int) -> Double {
        guard drinkCount > 0 else { return 0 }
        let glasses = waterEntries.reduce(0.0) { $0 + $1.volumeMl } / 250.0
        return glasses / Double(drinkCount)
    }

    // Water intake does not pharmacokinetically lower BAC. The pharmacology literature
    // is consistent on this. Function retained for API compatibility; returns input.
    static func applyHydration(bac: Double, ratio: Double) -> Double { bac }

    enum HydrationLevel: String {
        case none = "none", behind = "behind", balanced = "balanced", great = "great"
    }

    static func hydrationLevel(waterEntries: [WaterEntry], drinkCount: Int) -> HydrationLevel {
        guard drinkCount > 0 else { return .none }
        let ratio = computeHydrationRatio(waterEntries: waterEntries, drinkCount: drinkCount)
        if ratio <= 0 { return .none }
        if ratio < 0.85 { return .behind }
        if ratio < 1.25 { return .balanced }
        return .great
    }

    // MARK: - Live BAC for active event

    static func currentBAC(
        entries: [DrinkEntry],
        waterEntries: [WaterEntry],
        drinkTypes: [DrinkType],
        profile: UserProfile,
        eventStart: Date,
        stomachState: StomachState = .empty,
        stomachStateTimestamp: Date? = nil,
        foodEntries: [FoodEntry] = [],
        asOf time: Date = .now
    ) -> Double {
        let r           = profileR(profile: profile)
        let beta        = eliminationRate(profile: profile)
        let stTimestamp = stomachStateTimestamp ?? eventStart
        return bacAt(
            time,
            entries: entries, drinkTypes: drinkTypes,
            weightKg: profile.weightKg, r: r, beta: beta, sex: profile.sex,
            stomachState: stomachState, stomachStateTimestamp: stTimestamp,
            foodEntries: foodEntries
        )
    }

    static func interpolatedBAC(at time: Date, sorted points: [BACDataPoint]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if time <= first.date { return first.bac }
        if time >= last.date { return last.bac }
        guard let upper = points.firstIndex(where: { $0.date >= time }), upper > 0 else { return 0 }
        let before = points[upper - 1]
        let after = points[upper]
        let span = after.date.timeIntervalSince(before.date)
        guard span > 0 else { return before.bac }
        let fraction = time.timeIntervalSince(before.date) / span
        return before.bac + (after.bac - before.bac) * fraction
    }

    static func drinksInLastHour(entries: [DrinkEntry]) -> Int {
        let cutoff = Date().addingTimeInterval(-3600)
        return entries.filter { $0.timestamp >= cutoff }.reduce(0) { $0 + $1.quantity }
    }

    // Threshold at which a driver counts as "over". Zero-tolerance jurisdictions set the
    // statutory limit to 0.00, where any detectable alcohol is already over — comparing
    // against 0 makes "crossed the limit" untestable, so fall back to the display floor.
    static func drivingThreshold(limit: Double) -> Double {
        max(limit, bacFloor)
    }

    /// How far under the driving limit the pre-drink warning fires. The limit
    /// itself stays the legal number (0.08 shows as 0.08); the warning comes
    /// earlier, at 0.075 for a 0.08 limit, because the estimate has error and a
    /// driver should stop before the line, not on it.
    static let drivingWarningMargin = 0.005

    static func drivingWarningThreshold(limit: Double) -> Double {
        max(bacFloor, drivingThreshold(limit: limit) - drivingWarningMargin)
    }

    /// Highest BAC the curve reaches from `now` on. A drink logged this minute has
    /// barely started absorbing, so the BAC at `now` hides it; the peak ahead is
    /// what tells whether it will carry the user over a line.
    static func futurePeakBAC(_ points: [BACDataPoint], from now: Date, currentBAC: Double) -> Double {
        points.filter { $0.date >= now }.map(\.bac).reduce(currentBAC, max)
    }

    /// The curve from `now` on, one value every `step`, for the server to push to
    /// the lock screen while the app is asleep. Starts at `currentBAC` so the first
    /// push matches the number on screen, and stops at the first zero (sober)
    /// or after `maxCount` values. Empty when there is nothing to count down.
    static func lockScreenSchedule(
        _ points: [BACDataPoint], from now: Date, currentBAC: Double,
        step: TimeInterval = 300, maxCount: Int = 144
    ) -> [BACDataPoint] {
        guard currentBAC > 0 || points.contains(where: { $0.date > now && $0.bac > 0 }) else { return [] }
        var out = [BACDataPoint(date: now, bac: currentBAC)]
        var t = now.addingTimeInterval(step)
        while out.count < maxCount {
            let bac = (points.last.map { t > $0.date } ?? true) ? 0 : max(0, interpolatedBAC(at: t, sorted: points))
            out.append(BACDataPoint(date: t, bac: bac))
            if bac <= 0 { break }
            t = t.addingTimeInterval(step)
        }
        return out
    }

    // MARK: - Stomach / food factor

    // Returns (kA, FPM) at a drink moment. Effects from the user's declared start-of-night
    // stomach state and each logged food entry both decay linearly toward empty over
    // `stomachDecayMinutes`. The slowest absorption / highest FPM still in effect wins.
    static func computeStomachFactor(
        at drinkTime: Date,
        stomachState: StomachState,
        stomachStateTimestamp: Date,
        foodEntries: [FoodEntry]
    ) -> (kAPerHour: Double, firstPassFraction: Double) {

        let empty = kinetics(for: .empty)

        func resolved(state: StomachState, since: Date) -> (kA: Double, fpm: Double) {
            let minutes = max(0, drinkTime.timeIntervalSince(since) / 60)
            let weight  = max(0.0, 1.0 - minutes / stomachDecayMinutes)
            let k       = kinetics(for: state)
            let kA  = empty.kAPerHour         * (1 - weight) + k.kAPerHour         * weight
            let fpm = empty.firstPassFraction * (1 - weight) + k.firstPassFraction * weight
            return (kA, fpm)
        }

        var best = resolved(state: stomachState, since: stomachStateTimestamp)
        for entry in foodEntries where entry.timestamp <= drinkTime {
            let r = resolved(state: entry.type, since: entry.timestamp)
            if r.kA < best.kA  { best.kA  = r.kA }
            if r.fpm > best.fpm { best.fpm = r.fpm }
        }
        return (kAPerHour: best.kA, firstPassFraction: best.fpm)
    }

    // MARK: - Kinetics helpers

    // The published β is the *observed* descending-limb slope at C ≈ betaRefBAC, not the
    // true Vmax. Back-calibrate Vmax so the M-M rate equals β at that reference, then
    // M-M only bends slower below ~0.02 (the evidence-based tail correction).
    static func vmax(beta: Double) -> Double {
        beta * (michaelisKm + betaRefBAC) / betaRefBAC
    }

    // Empty-stomach gut absorption constant (1/h) as a function of beverage strength.
    // Gastric emptying is rate-limiting and fastest near ~20% v/v; dilute (beer) and very
    // strong (neat spirits) empty slower. Anchors calibrated so the integrated model
    // reproduces Mitchell 2014 Tmax at 0.5 g/kg (see BACCalculatorKineticsTests).
    static func absorptionRateEmpty(abv: Double) -> Double {
        let anchors: [(abv: Double, kA: Double)] = [
            (0, 1.5), (5, 3.5), (12.5, 4.3), (20, 10.0), (40, 6.0), (100, 4.0)
        ]
        if abv <= anchors.first!.abv { return anchors.first!.kA }
        if abv >= anchors.last!.abv  { return anchors.last!.kA }
        for i in 1..<anchors.count where abv <= anchors[i].abv {
            let lo = anchors[i - 1], hi = anchors[i]
            let t = (abv - lo.abv) / (hi.abv - lo.abv)
            return lo.kA + t * (hi.kA - lo.kA)
        }
        return anchors.last!.kA
    }
}
