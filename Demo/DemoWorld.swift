import Foundation

#if !DEBUG
#error("Demo/ is for debug builds only: the Release configuration must leave it out (EXCLUDED_SOURCE_FILE_NAMES).")
#endif

/// The demo: the real app, signed in as a made-up person in Mexico City, on fake services
/// and its own folder, for recording the app in the Simulator. A debug build launched with
/// `-TracksipDemo YES` (`scripts/run-demo.sh`) runs it; this folder is left out of Release
/// builds (`EXCLUDED_SOURCE_FILE_NAMES`), so nothing here ships.
///
/// Firebase is never configured in the demo (`FirebaseSetup`), and `FirebaseManager` holds
/// an offline account whose server calls return first. A call that still reached Firebase
/// would stop the app, never touch the project; `DemoNetwork` answers the demo's photo URLs
/// and refuses every other request made through `URLSession.shared`. It runs only as an app
/// of its own (`com.lorenzoog.siptrack.demo`, built with `TRACKSIP_BUNDLE_SUFFIX=.demo`), so
/// its files, defaults, notifications and Live Activity never mix with the real app's.
enum DemoWorld {
    static let isOn = isOn(arguments: ProcessInfo.processInfo.arguments, bundleId: Bundle.main.bundleIdentifier)

    /// Asked for by the launch argument only (never by a value saved in the defaults), and
    /// only in the demo's own app.
    static func isOn(arguments: [String], bundleId: String?) -> Bool {
        bundleId?.hasSuffix(".demo") == true && flag("-TracksipDemo", in: arguments)
    }

    /// `-TracksipDemoMorning YES` (`run-demo.sh --morning`): the morning after New Year's Eve.
    /// No night in progress; last night is "Año Nuevo", waiting for its check-in.
    static let isMorning = isOn && flag("-TracksipDemoMorning", in: ProcessInfo.processInfo.arguments)

    /// `name` followed by yes, true or 1.
    static func flag(_ name: String, in arguments: [String]) -> Bool {
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return false }
        return ["yes", "true", "1"].contains(arguments[index + 1].lowercased())
    }

    /// The demo account's uid, nil outside the demo.
    static var uid: String? { isOn ? DemoCast.me.uid : nil }

    /// The moment the world is laid out around: the launch, in the app's time zone
    /// (`run-demo.sh --hour` picks one where it is that hour).
    static let now = SharedNight.wholeSecond(Date())

    /// The start of the day tonight belongs to: today, or yesterday before 6 in the morning.
    /// "Last night" and every earlier night count back from it, so none overlaps tonight's.
    static func evening(of now: Date) -> Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        guard calendar.component(.hour, from: now) < 6 else { return day }
        return calendar.date(byAdding: .day, value: -1, to: day) ?? day
    }

    /// The services the app runs on in the demo, its world seeded fresh; nil outside it.
    static func services() -> AppServices? {
        guard isOn else { return nil }
        DemoNetwork.start()
        DemoDefaults.apply()
        let storage = DataStore(directory: DemoNights.reset())
        DemoNights.seed(storage, now: now, morning: isMorning)
        let account = DemoAccount()
        let social = DemoSocial(now: now, morning: isMorning)
        let liveNight = SystemLiveNight()
        if isMorning { liveNight.endLiveActivity() } else { DemoNights.startLockScreen(liveNight, now: now) }
        return AppServices(
            storage: storage, auth: account, reports: account, liveNight: liveNight,
            friendsPublishing: social, cloud: account, coach: account, coachReminders: SystemCoachReminders(),
            drinkLookup: account, monitoring: SilentMonitoring(), friends: social, social: social, activity: social,
            threads: social, photos: social,
            profileReads: FriendProfileReads(publicProfile: { await social.publicProfile(uid: $0) },
                                             stats: { await social.stats(uid: $0) }))
    }
}

/// The people of the demo: made up, Spanish names, Mexico City. Their avatars are the
/// abstract pictures in `Demo/Photos` (`demo-avatar-N.jpg`), served by `DemoNetwork`.
struct DemoPerson: Equatable, Sendable {
    let uid: String
    let username: String
    let name: String
    /// `demo-avatar-N`, nil for one shown with initials.
    let avatar: String?
    let color: String

    var profile: FriendProfile {
        FriendProfile(uid: uid, username: username, photoURL: avatar.map(DemoNetwork.url(for:)),
                      avatarColor: color, name: name)
    }
}

enum DemoCast {
    static let me = DemoPerson(uid: "demo-me", username: "sofi.rmz", name: "Sofía Ramírez",
                               avatar: "demo-avatar-1", color: "#F0A830")
    /// Out tonight, with a live night friends see.
    static let diego = DemoPerson(uid: "demo-diego", username: "diegoalv", name: "Diego Álvarez",
                                  avatar: "demo-avatar-2", color: "#5AC8FA")
    static let vale = DemoPerson(uid: "demo-vale", username: "vale.mtz", name: "Valeria Martínez",
                                 avatar: "demo-avatar-3", color: "#FF6B9D")
    static let mateo = DemoPerson(uid: "demo-mateo", username: "mateo_hdz", name: "Mateo Hernández",
                                  avatar: "demo-avatar-4", color: "#34C759")
    /// Friends staying in tonight.
    static let lucia = DemoPerson(uid: "demo-lucia", username: "lu.torres", name: "Lucía Torres",
                                  avatar: "demo-avatar-5", color: "#AF52DE")
    static let andres = DemoPerson(uid: "demo-andres", username: "andresgf", name: "Andrés García",
                                   avatar: nil, color: "#FF9500")
    /// Asked to be my friend.
    static let camila = DemoPerson(uid: "demo-camila", username: "cami.flores", name: "Camila Flores",
                                   avatar: "demo-avatar-6", color: "#FF3B30")
    static let emilio = DemoPerson(uid: "demo-emilio", username: "emi.rojas", name: "Emilio Rojas",
                                   avatar: nil, color: "#64D2FF")

    static let friends = [diego, vale, mateo, lucia, andres]
    static let outTonight = [diego, vale, mateo]
    static let requests = [camila, emilio]
    static let everyone = [me] + friends + requests

    static func person(_ uid: String) -> DemoPerson? { everyone.first { $0.uid == uid } }
}
