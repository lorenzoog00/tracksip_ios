import Foundation
import SipTrackActivityKit

/// The demo person's own data, written fresh at every demo launch into a folder of its
/// own: the profile, tonight's New Year's Eve in progress, last night (ended, photos, no
/// check-in yet), two months of earlier nights with photos, a goal, Coach's reports and an
/// earlier morning plan. The morning (`DemoWorld.isMorning`) has no night in progress and
/// makes last night the New Year's Eve. The app reads it all as it reads a real phone's files.
enum DemoNights {
    /// The live night's id; every other night is `demo-past-N`.
    static let liveId = "demo-live"
    static let lastNightId = "demo-past-0"

    /// The demo's folder, emptied. The night photos live where the app keeps them
    /// (`NightPhotoStore.rootFolder`), so the demo's are taken out of there too.
    static func reset() -> URL {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("TracksipDemo", isDirectory: true)
        try? files.removeItem(at: folder)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        for id in [liveId] + past.indices.map({ pastId($0) }) {
            try? files.removeItem(at: photoFolder(id))
        }
        return folder
    }

    static func seed(_ storage: DataStore, now: Date, morning: Bool) {
        storage.saveUserProfile(profile(now: now))
        var events: [NightEvent] = []
        var drinks: [DrinkEntry] = []
        var waters: [WaterEntry] = []
        var food: [FoodEntry] = []
        for night in nights(now: now, morning: morning) {
            events.append(night.event)
            for (index, sip) in night.sips.enumerated() {
                let id = "\(night.event.id)-\(index)"
                let time = night.event.startTime.addingTimeInterval(sip.minute * 60)
                switch sip.what {
                case .drink(let type):
                    drinks.append(DrinkEntry(id: id, eventId: night.event.id, drinkTypeId: type, timestamp: time,
                                             quantity: 1))
                case .water(let ml):
                    waters.append(WaterEntry(id: id, eventId: night.event.id, timestamp: time, volumeMl: ml))
                case .food(let kind):
                    food.append(FoodEntry(id: id, eventId: night.event.id, type: kind, timestamp: time))
                }
            }
            savePhotos(night.photos, of: night.event)
        }
        storage.saveEvents(events)
        storage.saveEntries(drinks)
        storage.saveWaterEntries(waters)
        storage.saveFoodEntries(food)
        storage.saveChallenges([goal(now: now)])
        storage.saveCoachReports(coachReports(now: now))
        let earlier = pastId(1)
        storage.saveMorningPlans([earlier: MorningRecord(
            id: earlier, symptoms: [.headache], severity: "mild", safety: PlanSafety(dontDrive: false, medicalHelp: false),
            plan: morningPlan, createdAt: events.first { $0.id == earlier }?.endTime ?? now)])
    }

    // MARK: The person

    private static func profile(now: Date) -> UserProfile {
        var profile = UserProfile()
        profile.sex = .female
        profile.weightKg = 62
        profile.heightCm = 165
        profile.birthYear = Calendar.current.component(.year, from: now) - 28
        profile.countryCode = "MX"
        profile.countryDetectionDisabled = true
        profile.disclaimerAcceptedAt = now.addingTimeInterval(-240 * 86400)
        profile.onboardingComplete = true
        profile.aiReportsEnabled = true
        profile.photoPostsNoticeSeen = true
        profile.showBACOnPhotos = false
        profile.favoriteDrinkIds = ["champagne", "margarita", "beer"]
        profile.liveActivityDrinkIds = ["champagne", "margarita", "beer"]
        return profile
    }

    // MARK: The nights

    enum Sip {
        case drink(String)
        case water(Double)
        case food(StomachState)
    }

    struct Night {
        var event: NightEvent
        /// Minutes after the start, and what was logged.
        var sips: [(minute: Double, what: Sip)]
        /// `demo-night-NN` pictures, taken this many minutes after the start.
        var photos: [(minute: Double, name: String)]
    }

    private struct PastNight {
        let daysAgo: Int
        let name: String
        let startHour: Double
        let hours: Double
        let drinks: [String]
        let photos: [String]
        /// A glass of water after every drink, not every other one.
        var waterAfterEach = false
    }

    /// New Year's Eve, as the morning finds it: last night, ended at 02:30.
    private static let newYearsEve = PastNight(
        daysAgo: 1, name: "Año Nuevo 🎆", startHour: 21, hours: 5.5,
        drinks: ["champagne", "champagne", "beer"],
        photos: ["demo-night-14", "demo-night-09", "demo-night-13", "demo-night-11", "demo-night-08"],
        waterAfterEach: true)

    /// Two months of nights out, latest first: mostly weekends, one weeknight dinner.
    private static let past: [PastNight] = [
        PastNight(daysAgo: 1, name: "Posada de la oficina 🎄", startHour: 20.5, hours: 5.5,
                  drinks: ["margarita", "michelada", "tequila", "paloma", "tequila"],
                  photos: ["demo-night-02", "demo-night-03", "demo-night-10", "demo-night-12"]),
        PastNight(daysAgo: 4, name: "Cena en Polanco", startHour: 20.75, hours: 3, drinks: ["red-wine", "red-wine"],
                  photos: ["demo-night-07"]),
        PastNight(daysAgo: 8, name: "Cumple de Diego 🎂", startHour: 21, hours: 5,
                  drinks: ["mezcal", "michelada", "mezcal", "gin-tonic", "mezcal", "beer"],
                  photos: ["demo-night-03", "demo-night-08", "demo-night-12"]),
        PastNight(daysAgo: 15, name: "Terraza en la Condesa", startHour: 19.5, hours: 4,
                  drinks: ["paloma", "paloma", "beer", "beer"], photos: ["demo-night-01", "demo-night-06"]),
        PastNight(daysAgo: 21, name: "Mezcalería en Coyoacán", startHour: 21.5, hours: 3.5,
                  drinks: ["mezcal", "mezcal", "cantarito", "mezcal"], photos: ["demo-night-04"]),
        PastNight(daysAgo: 29, name: "Boda de Ana y Luis 💍", startHour: 18, hours: 7,
                  drinks: ["champagne", "white-wine", "white-wine", "whiskey", "champagne", "tequila", "beer"],
                  photos: ["demo-night-10", "demo-night-02", "demo-night-07"]),
        PastNight(daysAgo: 36, name: "Karaoke en la Juárez 🎤", startHour: 22, hours: 4,
                  drinks: ["beer", "beer", "tequila", "beer", "vampiro"], photos: ["demo-night-09"]),
        PastNight(daysAgo: 43, name: "Noche de vinos", startHour: 20, hours: 3, drinks: ["red-wine", "red-wine", "red-wine"],
                  photos: ["demo-night-05"]),
        PastNight(daysAgo: 50, name: "Partido en el Azteca ⚽️", startHour: 19, hours: 4,
                  drinks: ["michelada", "beer", "beer", "michelada"], photos: ["demo-night-06"]),
        PastNight(daysAgo: 57, name: "Antro en Insurgentes", startHour: 22.5, hours: 5,
                  drinks: ["vodka", "rum-coke", "tequila", "rum-coke", "tequila", "mojito"],
                  photos: ["demo-night-11", "demo-night-03"]),
        PastNight(daysAgo: 64, name: "Tacos y chelas", startHour: 20, hours: 3, drinks: ["beer", "beer", "michelada"],
                  photos: ["demo-night-08"]),
    ]

    private static func pastId(_ index: Int) -> String { "demo-past-\(index)" }

    /// Every night of the demo, tonight's first; in the morning, no night in progress and
    /// New Year's Eve as last night.
    static func nights(now: Date, morning: Bool = false) -> [Night] {
        let earlier = past.enumerated().map { index, night in
            pastNight(index == 0 && morning ? newYearsEve : night, id: pastId(index), now: now)
        }
        return morning ? earlier : [liveNight(now: now)] + earlier
    }

    /// Tonight's start: tonight's 21:30 when that is past and under six hours ago, else two
    /// and a half hours before `now`.
    static func liveStart(now: Date) -> Date {
        let planned = DemoWorld.evening(of: now).addingTimeInterval(21.5 * 3600)
        let ago = now.timeIntervalSince(planned)
        // Whole seconds: the night is stored as ISO 8601 and shared in ms, and both must
        // name the night `DemoSocialWorld` keys my photos by.
        return SharedNight.wholeSecond(ago > 30 * 60 && ago < 6 * 3600 ? planned : now.addingTimeInterval(-150 * 60))
    }

    /// The toast photo of tonight, a minute and a half ago: Diego posts a minute ago
    /// (`DemoSocialWorld`), so opening the feed brings up their ¡Salud!.
    static let toastMinutesAgo = 1.5

    /// New Year's Eve: dinner and three glasses of champagne an hour apart, with water after
    /// each, so the level never leaves the low range. The dinner photo, then the toast.
    private static func liveNight(now: Date) -> Night {
        let start = liveStart(now: now)
        let sips: [(Double, Sip)] = [(8, .drink("champagne")), (25, .food(.fullMeal)), (60, .water(300)),
                                     (95, .drink("champagne")), (125, .water(300)), (160, .drink("champagne")),
                                     (175, .water(250))]
        let elapsed = now.timeIntervalSince(start) / 60
        let photos = [(minute: 40.0, name: "demo-night-14"), (minute: elapsed - toastMinutesAgo, name: "demo-night-11")]
        return Night(
            event: NightEvent(id: liveId, userId: DemoCast.me.uid, name: "Año Nuevo 🎆", startTime: start,
                              endTime: nil, drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil,
                              createdAt: start, stomachState: .fullMeal, stomachStateTimestamp: start),
            sips: sips.filter { $0.0 < elapsed - 2 }.map { (minute: $0.0, what: $0.1) },
            photos: photos.filter { $0.minute > 0 && $0.minute < elapsed - 1 })
    }

    /// Tonight on the lock screen. The app starts the Live Activity when a night starts, never
    /// for one already running at launch, so the demo starts it for its own; the app's ticks
    /// then keep it current. Its buttons are the profile's lock-screen drinks.
    static func startLockScreen(_ system: some LiveNightSystem, now: Date) {
        let quick = profile(now: now).liveActivityDrinkIds.compactMap { id in DrinkType.presets.first { $0.id == id } }
            .map { SipTrackActivityAttributes.QuickDrink(id: $0.id, name: $0.name, symbol: $0.sfSymbol) }
        system.startLiveActivity(eventName: liveNight(now: now).event.displayName, eventId: liveId, quickDrinks: quick)
    }

    private static func pastNight(_ night: PastNight, id: String, now: Date) -> Night {
        let evening = DemoWorld.evening(of: now)
        let day = Calendar.current.date(byAdding: .day, value: -night.daysAgo, to: evening) ?? evening
        let start = day.addingTimeInterval(night.startHour * 3600)
        let end = start.addingTimeInterval(night.hours * 3600)
        let gap = night.hours * 60 / Double(night.drinks.count + 1)
        var sips: [(minute: Double, what: Sip)] = [(minute: 15, what: .food(.fullMeal))]
        for (index, type) in night.drinks.enumerated() {
            let minute = gap * Double(index) + 10
            sips.append((minute: minute, what: .drink(type)))
            if night.waterAfterEach || index.isMultiple(of: 2) { sips.append((minute: minute + gap / 2, what: .water(300))) }
        }
        let photos = night.photos.enumerated().map { index, name in
            (minute: night.hours * 60 * Double(index + 1) / Double(night.photos.count + 1), name: name)
        }
        return Night(
            event: NightEvent(id: id, userId: DemoCast.me.uid, name: night.name, startTime: start, endTime: end,
                              drivingMode: false, bacLimit: nil, notes: nil, aiReport: nil, createdAt: start,
                              stomachState: .fullMeal, stomachStateTimestamp: start),
            sips: sips, photos: photos)
    }

    // MARK: Photos

    private static func photoFolder(_ eventId: String) -> URL {
        NightPhotoStore.rootFolder.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: eventId),
                                                          isDirectory: true)
    }

    /// Copies the bundled pictures in under the names the camera gives its photos, so each
    /// lands at its moment on the night's timeline.
    private static func savePhotos(_ photos: [(minute: Double, name: String)], of night: NightEvent) {
        let folder = photoFolder(night.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for photo in photos {
            guard let source = Bundle.main.url(forResource: photo.name, withExtension: "jpg") else { continue }
            let taken = night.startTime.addingTimeInterval(photo.minute * 60)
            try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(
                NightPhotoStore.fileName(takenAt: taken)))
        }
    }

    // MARK: Goals and the AI's words

    private static func goal(now: Date) -> Challenge {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: now) ?? now
        return Challenge(id: "demo-goal", type: .maxDrinksPerNight, target: 5, startDate: start,
                         endDate: start.addingTimeInterval(30 * 86400), createdAt: start, completed: false)
    }

    private static func coachReports(now: Date) -> [CoachReport] {
        let calendar = Calendar.current
        let week = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let month = calendar.date(byAdding: .month, value: -1, to: now) ?? now
        return [
            CoachReport(id: "demo-coach-week", type: .weekly, periodStart: week, periodEnd: now, report: coachText,
                        createdAt: now.addingTimeInterval(-3600)),
            CoachReport(id: "demo-coach-month", type: .monthly, periodStart: month, periodEnd: now, report: coachText,
                        createdAt: now.addingTimeInterval(-86400 * 2)),
        ]
    }

    static let coachText = """
        HEALTH CONTEXT: Saliste tres noches esta semana y tu nivel más alto fue la noche de los tequilas. \
        Las noches con cena antes de empezar se quedaron un tercio más abajo.

        NUTRITION & METABOLISM: Los tacos antes del primer mezcal hicieron la diferencia: \
        con el estómago lleno tu curva subió más despacio y bajó antes.

        BEHAVIORAL INSIGHT: Cuando alternas un vaso de agua cada dos tragos, terminas la noche \
        con un trago menos sin darte cuenta. Te funcionó en Coyoacán.

        OVERALL SYNTHESIS: Vas bien con tu meta de cinco tragos por noche. Para Año Nuevo: \
        cena fuerte, agua entre brindis y un taxi ya pedido para regresar.
        """

    static let morningPlan = MorningPlan(
        headline: "Una noche larga y cinco horas de sueño. Primero agua con sal, comida en una hora y luego sal a caminar.",
        rightNow: [
            PlanRemedy(icon: "drop.fill", title: "Un vaso grande de agua con electrolitos",
                       why: "La sal importa tanto como el agua. A sorbos, sin prisa."),
            PlanRemedy(icon: "pills.fill", title: "Ibuprofeno, no paracetamol",
                       why: "El paracetamol carga al hígado mientras sigue procesando el alcohol."),
        ],
        breakfast: PlanPhotoItem(itemId: "demo-chilaquiles", name: "Chilaquiles verdes con huevo",
                                 why: "Sal, grasa y proteína para levantar el azúcar en la sangre.",
                                 when: "antes de las 12", photoUrl: nil),
        fallback: PlanFallback(title: "Caldo de pollo y pan tostado."),
        activities: [
            PlanPhotoItem(itemId: "demo-walk", name: "20 minutos por el Parque México",
                          why: "La luz del día te reacomoda después de una desvelada.", when: nil, photoUrl: nil),
            PlanPhotoItem(itemId: "demo-nap", name: "Siesta antes de las 3",
                          why: "Máximo 90 minutos para que esta noche sí duermas.", when: nil, photoUrl: nil),
        ],
        skip: PlanSkip(title: "La del perro", why: "Solo empuja la cruda para más tarde.")
    )
}
