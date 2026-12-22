import Foundation

/// One photo's thread: reactions oldest first, as the summary's `reactors`, and comments
/// oldest first, as `getNightThread` answers them.
struct DemoThread {
    var reactions: [(uid: String, reaction: Reaction)] = []
    var comments: [ThreadComment] = []
}

/// Everything `DemoSocial` serves, as plain values: the people, my graph, the nights friends
/// see with their photos and threads, my activity inbox and the stats cards. Built fresh at
/// each launch around `now`, so tonight is always tonight and nothing is kept.
struct DemoSocialWorld {
    var profiles: [String: FriendProfile]
    var friends: [String]
    var incoming: [IncomingFriendRequest]
    var outgoing: [String] = []
    var blocked: [String] = []
    var liveNights: [String: SharedNight] = [:]
    var endedNights: [String: [SharedNight]] = [:]
    /// By the night's id (`NightKey(owner:startedAt:).id`), oldest first.
    var photos: [String: [PhotoPost]] = [:]
    /// By the photo's id (`NightKey(owner:startedAt:photoId:).id`).
    var threads: [String: DemoThread] = [:]
    var activity: [ActivityItem] = []
    var seenAt: Date?
    var stats: [String: ProfileStats] = [:]
    var suggestions: [PersonSuggestion]
    var contacts: [FriendProfile]
}

// MARK: - The people beyond the cast

/// Made-up people who are not friends: one I asked, two "you might know".
enum DemoStrangers {
    static let regina = DemoPerson(uid: "demo-regina", username: "regi.ortiz", name: "Regina Ortiz",
                                   avatar: nil, color: "#5856D6")
    static let santiago = DemoPerson(uid: "demo-santiago", username: "santi.cruz", name: "Santiago Cruz",
                                     avatar: nil, color: "#30B0C7")
    static let ximena = DemoPerson(uid: "demo-ximena", username: "xime.prdz", name: "Ximena Paredes",
                                   avatar: nil, color: "#FF2D55")
    static let all = [regina, santiago, ximena]
}

// MARK: - The world as data

extension DemoSocialWorld {
    private typealias Cast = DemoCast

    /// A night as it was drunk: who, their body for the BAC curve, drinks and photos by
    /// minutes after the start. A live night leaves out whatever is still ahead of `now`.
    private struct NightPlan {
        var person: DemoPerson
        var sex: Sex
        var weightKg: Double
        var start: Date
        /// nil: still going.
        var hours: Double?
        /// What they had eaten, for the curve; nil: an empty stomach.
        var stomach: StomachState? = nil
        var drinks: [(minute: Double, type: String)]
        var photos: [PhotoPlan]
    }

    private struct PhotoPlan {
        var minute: Double
        var image: String
        var reactions: [(DemoPerson, Reaction)] = []
        /// Seven minutes apart from the photo on, closer for a photo of a moment ago.
        var comments: [(DemoPerson, String)] = []
        /// On a night still going: taken this many minutes before `now` instead.
        var minutesAgo: Double? = nil
    }

    /// New Year's Eve with friends: tonight, still going, or last night in the morning
    /// (`DemoWorld.isMorning`). Lucía and Andrés's nights are always last night's.
    static func evening(of now: Date, morning: Bool = false) -> DemoSocialWorld {
        var builder = Builder(now: now)
        let me = Cast.me, diego = Cast.diego, vale = Cast.vale, mateo = Cast.mateo
        let lucia = Cast.lucia, andres = Cast.andres
        func newYear(_ hour: Double, hoursAgo: Double) -> Date {
            morning ? builder.lastNight(at: hour) : builder.tonight(Int(hour), Int(hour * 60) % 60, orHoursAgo: hoursAgo)
        }
        let hours: Double? = morning ? 5 : nil

        // Diego with family in la Roma, Vale on a rooftop in la Condesa, Mateo in Monterrey: each
        // posts around midnight, champagne last. Diego's photo comes a minute after my toast.
        builder.add(NightPlan(
            person: diego, sex: .male, weightKg: 76, start: newYear(20.5, hoursAgo: 3), hours: hours, stomach: .fullMeal,
            drinks: [(0, "beer"), (60, "red-wine"), (150, "champagne")],
            photos: [
                PhotoPlan(minute: 90, image: "demo-night-14", reactions: [(me, .beer), (lucia, .beer)],
                          comments: [(lucia, "¡Qué mesa! 😍")]),
                PhotoPlan(minute: 210, image: "demo-night-08",
                          reactions: [(vale, .beer), (mateo, .beer)],
                          comments: [(mateo, "¡Feliz año, banda! 🎆")], minutesAgo: 1),
            ]))
        builder.add(NightPlan(
            person: vale, sex: .female, weightKg: 58, start: newYear(21, hoursAgo: 2.5), hours: hours, stomach: .fullMeal,
            drinks: [(0, "paloma"), (90, "champagne")],
            photos: [
                PhotoPlan(minute: 60, image: "demo-night-09", reactions: [(diego, .beer)]),
                PhotoPlan(minute: 180, image: "demo-night-13",
                          reactions: [(diego, .beer), (mateo, .beer), (lucia, .water)],
                          comments: [(mateo, "¡Feliz año desde Monterrey! 🎆"), (lucia, "agüita entre brindis 💧"),
                                     (vale, "los vemos el 2 🫶")], minutesAgo: 9),
            ]))
        builder.add(NightPlan(
            person: mateo, sex: .male, weightKg: 82, start: newYear(21.75, hoursAgo: 1.8), hours: hours,
            stomach: .fullMeal, drinks: [(0, "beer"), (60, "champagne")],
            photos: [
                PhotoPlan(minute: 120, image: "demo-night-05", reactions: [(diego, .water), (vale, .beer)],
                          comments: [(vale, "@\(me.username) ¿a qué hora llegas mañana? ✨")], minutesAgo: 7),
            ]))

        // Last night: Lucía's dinner and Andrés's beers.
        builder.add(NightPlan(
            person: lucia, sex: .female, weightKg: 62, start: builder.lastNight(at: 20), hours: 5,
            drinks: [(0, "red-wine"), (45, "red-wine"), (100, "gin-tonic"), (160, "gin-tonic")],
            photos: [PhotoPlan(minute: 70, image: "demo-night-12", reactions: [(me, .beer), (vale, .beer)],
                               comments: [(me, "¡Qué bonita noche! 🍷"), (lucia, "La próxima vienes, ¿eh?")])]))
        builder.add(NightPlan(
            person: andres, sex: .male, weightKg: 75, start: builder.lastNight(at: 22), hours: 4,
            drinks: [(0, "beer"), (35, "beer"), (80, "tequila"), (120, "beer"), (170, "beer")], photos: []))

        // Mine, as `DemoNights` logs them: last night and, unless it is the morning, tonight.
        let mine = DemoNights.nights(now: now, morning: morning)
        let threads: [String: PhotoPlan] = Dictionary(uniqueKeysWithValues: [
            PhotoPlan(minute: 0, image: "demo-night-10", reactions: [(diego, .beer), (vale, .beer), (lucia, .beer),
                                                                     (mateo, .water)]),
            PhotoPlan(minute: 0, image: "demo-night-11", reactions: [(vale, .beer), (andres, .water)],
                      comments: [(diego, "Esa foto 🔥"), (lucia, "¡Qué noche! 🙌")]),
            PhotoPlan(minute: 0, image: "demo-night-13", reactions: [(vale, .beer), (mateo, .beer)]),
        ].map { ($0.image, $0) })
        for night in mine where night.event.id == DemoNights.lastNightId || night.event.id == DemoNights.liveId {
            builder.add(NightPlan(
                person: me, sex: .female, weightKg: 62, start: night.event.startTime,
                hours: night.event.endTime.map { $0.timeIntervalSince(night.event.startTime) / 3600 },
                stomach: night.event.stomachState,
                drinks: night.sips.compactMap { sip in
                    if case .drink(let type) = sip.what { return (sip.minute, type) } else { return nil }
                },
                photos: night.photos.map { photo in
                    var plan = threads[photo.name] ?? PhotoPlan(minute: 0, image: photo.name)
                    plan.minute = photo.minute
                    return plan
                }))
        }

        builder.addActivity()
        return builder.world
    }

    // MARK: Stats, suggestions, requests

    /// The stats cards friends publish, made up to match how each of them drinks.
    private static func stats(now: Date) -> [String: ProfileStats] {
        func since(_ months: Int) -> Date { Calendar.current.date(byAdding: .month, value: -months, to: now) ?? now }
        return [
            Cast.diego.uid: ProfileStats(nights: 47, avgDrinks: 5.8, avgWater: 1.2, favoriteDrink: "Mezcal",
                                         memberSince: since(14)),
            Cast.vale.uid: ProfileStats(nights: 31, avgDrinks: 3.1, avgWater: 2.4, favoriteDrink: "Paloma",
                                        memberSince: since(11)),
            Cast.mateo.uid: ProfileStats(nights: 22, avgDrinks: 4.2, avgWater: 1.8, favoriteDrink: "Michelada",
                                         memberSince: since(9)),
            Cast.lucia.uid: ProfileStats(nights: 18, avgDrinks: 2.7, avgWater: 3.0, favoriteDrink: "Red Wine",
                                         memberSince: since(6)),
            Cast.andres.uid: ProfileStats(nights: 39, avgDrinks: 4.9, avgWater: 0.8, favoriteDrink: "Beer",
                                          memberSince: since(13)),
        ]
    }

    private static func suggestions() -> [PersonSuggestion] {
        [PersonSuggestion(profile: Cast.camila.profile, reason: .mutualFriends(count: 3, via: Cast.diego.username)),
         PersonSuggestion(profile: DemoStrangers.santiago.profile,
                          reason: .mutualFriends(count: 2, via: Cast.mateo.username)),
         PersonSuggestion(profile: Cast.emilio.profile, reason: .mutualFriends(count: 1, via: Cast.vale.username)),
         PersonSuggestion(profile: DemoStrangers.ximena.profile, reason: .contact)]
    }

    // MARK: - Building

    private struct Builder {
        let now: Date
        let calendar = Calendar.current
        var world: DemoSocialWorld
        /// Each planned photo as posted, by its owner and image, for the activity rows about it.
        private var posts: [String: PhotoPost] = [:]

        init(now: Date) {
            self.now = now
            let people = DemoCast.everyone + DemoStrangers.all
            world = DemoSocialWorld(
                profiles: Dictionary(people.map { ($0.uid, $0.profile) }, uniquingKeysWith: { first, _ in first }),
                friends: DemoCast.friends.map(\.uid),
                incoming: [IncomingFriendRequest(from: DemoCast.camila.uid, sentAt: now.addingTimeInterval(-15 * 60)),
                           IncomingFriendRequest(from: DemoCast.emilio.uid, sentAt: now.addingTimeInterval(-26 * 3600))],
                outgoing: [DemoStrangers.regina.uid],
                stats: DemoSocialWorld.stats(now: now),
                suggestions: DemoSocialWorld.suggestions(),
                contacts: [DemoStrangers.ximena.profile, DemoStrangers.regina.profile])
        }

        /// Tonight's `hour:minute` (`DemoWorld.evening`) when that is past and under six hours
        /// ago, else `hoursAgo` before `now`, as `DemoNights` starts my own night.
        func tonight(_ hour: Int, _ minute: Int, orHoursAgo hoursAgo: Double) -> Date {
            let planned = DemoWorld.evening(of: now).addingTimeInterval(Double(hour * 3600 + minute * 60))
            let ago = now.timeIntervalSince(planned)
            let start = ago > 0 && ago < 6 * 3600 ? planned : now.addingTimeInterval(-hoursAgo * 3600)
            return SharedNight.wholeSecond(start)
        }

        /// Yesterday at `hour` (fractions are minutes), counted as `DemoNights` counts its days.
        func lastNight(at hour: Double) -> Date {
            let evening = DemoWorld.evening(of: now)
            return (calendar.date(byAdding: .day, value: -1, to: evening) ?? evening).addingTimeInterval(hour * 3600)
        }

        /// Never ahead of `now`: a comment planned after a photo taken a moment ago.
        private func past(_ date: Date) -> Date { min(date, now.addingTimeInterval(-5)) }

        mutating func add(_ plan: NightPlan) {
            let end = plan.hours.map { plan.start.addingTimeInterval($0 * 3600) }
            let until = end ?? now.addingTimeInterval(-60)
            func at(_ minute: Double) -> Date { plan.start.addingTimeInterval(minute * 60) }

            let event = NightEvent(id: "demo-shared-\(plan.person.uid)", userId: plan.person.uid, name: nil,
                                   startTime: plan.start, endTime: end, drivingMode: false, bacLimit: nil, notes: nil,
                                   aiReport: nil, createdAt: plan.start, stomachState: plan.stomach,
                                   stomachStateTimestamp: plan.start)
            let entries = plan.drinks.filter { at($0.minute) <= until }.enumerated().map { index, drink in
                DrinkEntry(id: "\(event.id)-\(index)", eventId: event.id, drinkTypeId: drink.type,
                           timestamp: at(drink.minute), quantity: 1)
            }
            var body = UserProfile()
            body.sex = plan.sex
            body.weightKg = plan.weightKg
            let points = BACCalculator.bacTimeline(entries: entries, drinkTypes: DrinkType.presets, profile: body,
                                                   eventStart: plan.start, stomachState: plan.stomach ?? .empty)
            let night = SharedNight.build(event: event, entries: entries, drinkTypes: DrinkType.presets, points: points)
            if end == nil {
                world.liveNights[plan.person.uid] = night
            } else {
                world.endedNights[plan.person.uid, default: []].append(night)
            }

            for photo in plan.photos {
                let taken = end == nil ? photo.minutesAgo.map { now.addingTimeInterval(-$0 * 60) } : nil
                let takenAt = taken ?? at(photo.minute)
                guard takenAt <= until, takenAt >= plan.start else { continue }
                addPhoto(photo, takenAt: takenAt, owner: plan.person, night: night)
            }
        }

        private mutating func addPhoto(_ plan: PhotoPlan, takenAt: Date, owner: DemoPerson, night: SharedNight) {
            let drunk = night.drinks.filter { $0.at <= takenAt }
            let post = PhotoPost(id: PhotoPostId.make(), owner: owner.uid, startedAt: night.startedAtMs, takenAt: takenAt,
                                 mainURL: DemoNetwork.url(for: plan.image), drinkName: drunk.last?.name,
                                 drinkIcon: drunk.last?.icon, drinkNumber: drunk.count, bac: nil)
            let nightKey = NightKey(owner: owner.uid, night: night)
            world.photos[nightKey.id, default: []].append(post)
            posts[owner.uid + plan.image] = post

            var thread = DemoThread()
            thread.reactions = plan.reactions.map { (uid: $0.0.uid, reaction: $0.1) }
            let gap = min(7 * 60, now.timeIntervalSince(takenAt) / Double(plan.comments.count + 1))
            for (index, comment) in plan.comments.enumerated() {
                let at = past(takenAt.addingTimeInterval(Double(index + 1) * gap))
                thread.comments.append(DemoSocial.comment(comment.1, by: comment.0.profile, at: at,
                                                          people: Array(world.profiles.values)))
            }
            world.threads[NightKey(owner: owner.uid, startedAt: night.startedAtMs, photoId: post.id).id] = thread
        }

        /// My inbox: reactions and a comment on my toast, a mention and a reply around
        /// midnight (both unseen), and Andrés accepting my request days ago.
        mutating func addActivity() {
            let me = DemoCast.me
            var rows: [ActivityItem] = [
                ActivityItem(id: "a_\(DemoCast.andres.uid)", kind: .accepted, at: now.addingTimeInterval(-3 * 86_400),
                             opened: true, from: DemoCast.andres.uid, fromName: DemoCast.andres.username),
            ]
            if let post = posts[me.uid + "demo-night-11"], let photo = activityPhoto(post),
               let reactions = world.threads[photo.key.id]?.reactions, !reactions.isEmpty {
                // As the server writes the row: the three newest reactors first, everyone counted.
                let newest = reactions.reversed().prefix(3).map { entry in
                    ActivityReactor(uid: entry.uid, username: world.profiles[entry.uid]?.username ?? "",
                                    reaction: entry.reaction)
                }
                rows.append(ActivityItem(
                    id: "r_\(photo.key.id)", kind: .reaction, at: past(post.takenAt.addingTimeInterval(50 * 60)),
                    opened: true, photo: photo, reactors: newest, count: reactions.count,
                    reactions: Reaction.allCases.filter { reaction in reactions.contains { $0.reaction == reaction } }))
            }
            var fresh: [Date] = []
            let commentRows: [(owner: DemoPerson, image: String, by: DemoPerson, kind: ActivityKind)] = [
                (me, "demo-night-11", DemoCast.lucia, .comment),
                (DemoCast.mateo, "demo-night-05", DemoCast.vale, .mention),
                (DemoCast.diego, "demo-night-08", DemoCast.mateo, .reply),
            ]
            for row in commentRows {
                guard let post = posts[row.owner.uid + row.image], let photo = activityPhoto(post),
                      let comment = world.threads[photo.key.id]?.comments.last(where: { $0.uid == row.by.uid })
                else { continue }
                rows.append(ActivityItem(id: "c_\(comment.id)", kind: row.kind, at: comment.at, opened: false,
                                         from: row.by.uid, fromName: row.by.username, photo: photo,
                                         commentId: comment.id, text: comment.text))
                if post.owner != me.uid { fresh.append(comment.at) }
            }
            world.activity = rows.sorted { $0.at > $1.at }
            // The bell was last opened just before tonight's mention and reply.
            world.seenAt = fresh.min().map { $0.addingTimeInterval(-60) } ?? now.addingTimeInterval(-3600)
        }

        private func activityPhoto(_ post: PhotoPost) -> ActivityPhoto? {
            guard let owner = world.profiles[post.owner] else { return nil }
            return ActivityPhoto(owner: post.owner, ownerName: owner.username, startedAt: post.startedAt,
                                 photoId: post.id, thumbURL: post.mainURL)
        }
    }
}
