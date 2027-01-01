import Foundation

/// Everything that asks the app to open something from outside the screen on show: a URL (a
/// friend link, or a widget's or the Live Activity's link), a tapped push, the Lock Screen
/// camera button, the morning notification and the "Still out?" notification. Each becomes
/// one of these, and `DeepLinkPlan` says what it does.
enum DeepLink: Equatable {
    /// A friend link (`https://tracksip.online/u/<name>`, the older
    /// `https://looqs.online/siptrack/u/<name>` or `siptrack://u/<name>`), or the push for a
    /// contact who joined: the add-friend sheet.
    case addFriend(username: String)
    /// `siptrack://drink?event=<id>&type=<id>`: logs a drink. Opens nothing.
    case logDrink(eventId: String, drinkTypeId: String)
    /// `siptrack://water?event=<id>`: logs a glass of water. Opens nothing.
    case logWater(eventId: String)
    /// `siptrack://camera?event=<id>` or the Lock Screen camera button: the night camera.
    case camera(eventId: String)
    /// A friend push that names no request or acceptance: the full list of friends.
    case friends
    /// A friend request push: the bell's list, on that request.
    case friendRequest(username: String)
    /// "Accepted your request": the new friend's profile. `itemId` is its row in the bell.
    case friendAccepted(username: String, itemId: String?)
    /// "Started a night": that night while it is shown, else the friend's profile.
    case friendNight(username: String, night: NightKey, itemId: String?)
    /// A push with nothing more to show than Social itself.
    case social
    /// An update announcement: the App Store page.
    case appStore
    /// A reaction, comment, reply or mention on a photo: that photo, with the comment marked.
    case photo(owner: String, startedAt: Int64, photoId: String, commentId: String?, itemId: String?)
    /// The morning notification, tapped or answered with a quick answer, and the in-app
    /// "Check in" buttons: that night's check-in.
    case morningCheckIn(eventId: String, preselected: Symptom?)
    /// The morning notification or a memory tapped, or its row in the bell: that night's
    /// recap, which ends on the check-in while the night still has one due.
    case morningRecap(eventId: String)
    /// The "Still out?" notification, tapped or answered.
    case idleNight(eventId: String, answer: IdleNight.Answer)
}

extension DeepLink {
    /// The link in a URL the app was opened with, or nil for any other URL. A friend link
    /// first; then `siptrack://<drink|water|camera>?event=<id>`, which widgets and the Live
    /// Activity open.
    init?(url: URL) {
        if let username = FriendLink.username(from: url) {
            self = .addFriend(username: username)
            return
        }
        guard url.scheme == "siptrack",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let eventId = components.queryItems?.first(where: { $0.name == "event" })?.value
        else { return nil }
        switch url.host {
        case "drink":
            guard let typeId = components.queryItems?.first(where: { $0.name == "type" })?.value
            else { return nil }
            self = .logDrink(eventId: eventId, drinkTypeId: typeId)
        case "water":
            self = .logWater(eventId: eventId)
        case "camera":
            self = .camera(eventId: eventId)
        default:
            return nil
        }
    }

    /// Where a tapped push leads (`PushRoute` reads the push itself).
    init(push route: PushRoute) {
        switch route {
        case .friends:
            self = .friends
        case .friendRequest(let username):
            self = .friendRequest(username: username)
        case .friendAccepted(let username, let itemId):
            self = .friendAccepted(username: username, itemId: itemId)
        case .friendNight(let username, let owner, let startedAt, let itemId):
            self = .friendNight(username: username, night: NightKey(owner: owner, startedAt: startedAt), itemId: itemId)
        case .add(let username):
            self = .addFriend(username: username)
        case .social:
            self = .social
        case .appStore:
            self = .appStore
        case .thread(let owner, let startedAt, let photoId, let commentId, let itemId):
            self = .photo(owner: owner, startedAt: startedAt, photoId: photoId,
                          commentId: commentId, itemId: itemId)
        }
    }
}

/// `siptrack://drink` and `siptrack://water` (widgets, Live Activity) log only into
/// the active night.
enum LogDeepLink {
    nonisolated static func accepts(eventId: String, activeEventId: String?) -> Bool {
        !eventId.isEmpty && eventId == activeEventId
    }
}

/// What a link's outcome depends on, read from the app when the link arrives.
nonisolated struct DeepLinkContext: Equatable {
    /// The running night of the account on this phone.
    var activeEventId: String? = nil
    /// The nights whose morning plan already exists.
    var nightsWithMorningPlan: Set<String> = []
    /// The night the Home check-in card is for (`ReportsStore.morningCheckInEventId`).
    var checkInEventId: String? = nil
}

/// What a link asks of the night's data rather than of the screen.
enum NightCommand: Equatable {
    case logDrink(eventId: String, drinkTypeId: String)
    case logWater(eventId: String)
    /// "End night" on the "Still out?" notification.
    case end(eventId: String)
    /// "I'm still out", or a tap on that notification: the quiet clock starts again.
    case stillOut(eventId: String)
}

/// One thing the Router does for a link.
enum DeepLinkStep: Equatable {
    case selectTab(AppTab)
    /// The add-friend sheet, on Social.
    case addFriend(username: String)
    /// A photo, the bell's list, or a friend's night or profile, on Social.
    case activity(ActivityOpen)
    /// The full list of friends, on Search.
    case friends
    case appStore
    case camera(eventId: String)
    /// The morning check-in, or with `recap` the night's recap ahead of it.
    case checkIn(eventId: String, preselected: Symptom?, recap: Bool = false)
    /// The night's own screen, on Nights.
    case night(eventId: String)
    /// Nothing on screen: the night's data changes.
    case run(NightCommand)
}

/// Decides what each link does. Pure, so the whole table is tested, the links and pushes
/// older versions of the app still send included.
enum DeepLinkPlan {
    static func steps(for link: DeepLink, in context: DeepLinkContext) -> [DeepLinkStep] {
        switch link {
        case .addFriend(let username):
            return [.addFriend(username: username)]
        case .logDrink(let eventId, let drinkTypeId):
            // Logging links only count for the night that is running: any app can open a
            // siptrack:// URL, and an old or guessed id must not log.
            guard LogDeepLink.accepts(eventId: eventId, activeEventId: context.activeEventId) else { return [] }
            return [.run(.logDrink(eventId: eventId, drinkTypeId: drinkTypeId))]
        case .logWater(let eventId):
            guard LogDeepLink.accepts(eventId: eventId, activeEventId: context.activeEventId) else { return [] }
            return [.run(.logWater(eventId: eventId))]
        case .camera(let eventId):
            // Whatever the night: RootView checks one is still running when it serves this.
            return [.camera(eventId: eventId)]
        case .friends:
            return [.friends]
        case .friendRequest(let username):
            return [.activity(.requests(username: username))]
        case .friendAccepted(let username, let itemId):
            return [.activity(.friend(username: username, itemId: itemId))]
        case .friendNight(let username, let night, let itemId):
            return [.activity(.friend(username: username, itemId: itemId, night: night))]
        case .social:
            return [.selectTab(.social)]
        case .appStore:
            return [.appStore]
        case .photo(let owner, let startedAt, let photoId, let commentId, let itemId):
            // A push names nobody: the photo's screen takes the owner's name from the night.
            return [.activity(.photo(ActivityPhotoTarget(
                key: NightKey(owner: owner, startedAt: startedAt, photoId: photoId),
                ownerName: "",
                commentId: commentId,
                itemId: itemId
            )))]
        case .morningCheckIn(let eventId, let preselected):
            // Only the night the Home card is for, or one whose plan already exists (the
            // check-in then shows the plan, with no tile to pick). An old notification for
            // any other night (a newer night started, or more than 48 h went by) just opens
            // the app.
            let hasPlan = context.nightsWithMorningPlan.contains(eventId)
            guard hasPlan || context.checkInEventId == eventId else { return [] }
            return [.checkIn(eventId: eventId, preselected: hasPlan ? nil : preselected)]
        case .morningRecap(let eventId):
            return [.checkIn(eventId: eventId, preselected: nil, recap: true)]
        case .idleNight(let eventId, let answer):
            // Only the running night answers; the question about any other is stale.
            guard context.activeEventId == eventId else { return [] }
            switch answer {
            case .end:
                return [.run(.end(eventId: eventId))]
            case .stillOut:
                return [.run(.stillOut(eventId: eventId))]
            case .open:
                return [.run(.stillOut(eventId: eventId)), .night(eventId: eventId)]
            }
        }
    }
}

/// What RootView does with a friend link or a tapped activity push that is waiting for
/// Social. Pure, so the order of the checks is tested. RootView asks again whenever the
/// answer changes, and a held friend link comes back on `.showSocial`.
nonisolated enum PendingLinkGate: Equatable {
    /// A cold launch (a tapped push or link) restores the stored session a moment after the
    /// first frame: leave it waiting, and ask again when sign-in changes.
    case wait
    /// Nobody signed in, or the tabs are not on screen (onboarding, the update wall): a
    /// friend link is kept on the phone (`HeldFriendLink`) until they are; an activity push,
    /// which belongs to an account, is forgotten.
    case hold
    /// Switch to Social, which shows it and clears it.
    case showSocial

    /// `sessionStored`: an account is known on this phone (`SessionStore.currentUserId`).
    static func decide(signedIn: Bool, sessionStored: Bool, tabsShowing: Bool) -> PendingLinkGate {
        if !signedIn && sessionStored { return .wait }
        guard tabsShowing, signedIn else { return .hold }
        return .showSocial
    }
}

/// A friend link opened before its sheet could show: signed out, on the welcome, while
/// signing up or in onboarding. Signing in with Apple or Google, or verifying an email,
/// can leave the app, and iOS may end it meanwhile, so the link is kept in `UserDefaults`
/// with the time it was opened, for a week, like an invite's "Invited" mark.
struct HeldFriendLink {
    nonisolated static let key = "heldFriendLink"
    /// How long a held link waits for the tabs.
    nonisolated static let keptFor: TimeInterval = Invite.invitedFor

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Keeps `username`, opened at `now`. A name that is not a valid username is never
    /// kept. The same name again keeps its first time; a different one replaces it.
    func hold(_ username: String, now: Date = Date()) {
        guard FriendLink.isValid(username) else { return }
        if let held = stored, held.username == username,
           now.timeIntervalSince(held.openedAt) < Self.keptFor { return }
        let entry: [String: Any] = ["username": username, "openedAt": now.timeIntervalSince1970]
        defaults.set(entry, forKey: Self.key)
    }

    /// The held name, once: taking it empties the holder. Nil when nothing is held, or
    /// when it was opened a week or more before `now`, and then it is cleared as well.
    func take(now: Date = Date()) -> String? {
        let held = stored
        clear()
        guard let held, now.timeIntervalSince(held.openedAt) < Self.keptFor else { return nil }
        return held.username
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }

    private var stored: (username: String, openedAt: Date)? {
        guard let raw = defaults.dictionary(forKey: Self.key),
              let username = raw["username"] as? String, FriendLink.isValid(username),
              let seconds = raw["openedAt"] as? Double
        else { return nil }
        return (username, Date(timeIntervalSince1970: seconds))
    }
}
