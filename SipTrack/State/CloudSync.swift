import Foundation

/// The account's copy of this phone's data: the push every store sends its changes through,
/// the merge of a pull into the stores, "Retry" after "Sync failed", and the quiet pull on
/// each foreground. Built by `AppLifecycle`.
@MainActor
final class CloudSync {
    /// Sends a change to the account; a failure lights "Sync failed".
    let push: NightOperations.Push

    private let service: any CloudSyncService
    private let nightStore: NightStore
    private let catalog: DrinkCatalogStore
    private let challenges: ChallengesStore
    private let profile: ProfileStore
    private let session: SessionStore
    private let coach: CoachStore
    private let liveNight: LiveNightController
    private let sharedNight: SharedNightSync
    private let profileStats: ProfileStatsPublisher
    private let nightOps: NightOperations
    /// False while the phone's files are unread (`AppLifecycle.localDataReady`).
    private let isReady: () -> Bool
    /// The "Retry" under way, if any.
    private var retry: Task<Void, Never>?

    init(service: any CloudSyncService, push: @escaping NightOperations.Push, nights: NightStore, catalog: DrinkCatalogStore, challenges: ChallengesStore,
         profile: ProfileStore, session: SessionStore, coach: CoachStore, liveNight: LiveNightController,
         sharedNight: SharedNightSync, profileStats: ProfileStatsPublisher, nightOps: NightOperations,
         isReady: @escaping () -> Bool) {
        self.service = service
        self.push = push
        nightStore = nights
        self.catalog = catalog
        self.challenges = challenges
        self.profile = profile
        self.session = session
        self.coach = coach
        self.liveNight = liveNight
        self.sharedNight = sharedNight
        self.profileStats = profileStats
        self.nightOps = nightOps
        self.isReady = isReady
        catalog.onSave = { [weak self] type in self?.send { try await $0.pushDrinkType(type) } }
        catalog.onDelete = { [weak self] id in self?.send { try await $0.deleteDrinkType(id) } }
        challenges.onAdd = { [weak self] goal in self?.send { try await $0.pushChallenge(goal) } }
        challenges.onDelete = { [weak self] id in self?.send { try await $0.deleteChallenge(id) } }
    }

    /// The push every store uses, built once by `AppLifecycle`: a change that still fails after
    /// the retries lights "Sync failed". The changes go out one at a time, in the order they
    /// were made, so a delete and its undo, or two quick edits of one night, reach the account
    /// as they happened. A change made under one account is dropped if another is signed in
    /// by the time it runs: it would land in that account.
    static func push(_ service: any CloudSyncService, uid: @escaping @MainActor () -> String?,
                     failed: @escaping @MainActor () -> Void) -> NightOperations.Push {
        let queue = CloudWriteQueue()
        return { operation in
            let owner = uid()
            queue.enqueue {
                guard uid() == owner else { return }
                let ok = await service.attempt(operation)
                if !ok { failed() }
            }
        }
    }

    /// Reads the account, noting the ledger's last write first (`PulledData.writeFence`).
    static func pull(_ service: any CloudSyncService, nights: NightStore) async -> FirebaseManager.PulledData {
        let fence = nights.cloudLedger.writeCount
        var data = await service.pullUserData()
        data.writeFence = fence
        return data
    }

    /// Sends a night or a drink as this phone holds it when its turn in the queue comes, or its
    /// delete when it is gone by then. "Retry" and the merge use it: a copy taken earlier could
    /// bring back what was deleted or edited meanwhile.
    func resend(_ key: CloudLedger.Key) {
        let number = nightStore.beginCloudWrite(key)
        push { [weak self] in try await self?.sendCurrent(key, write: number) }
    }

    private func sendCurrent(_ key: CloudLedger.Key, write number: Int) async throws {
        switch key {
        case .night(let id):
            if let event = nightStore.events.first(where: { $0.id == id }) {
                try await service.pushEvent(event)
                nightStore.finishCloudWrite(key, write: number)
            } else {
                try await service.deleteEvent(id)
                nightStore.finishCloudWrite(key, write: number, deleted: true)
            }
        case .drink(let id):
            if let entry = nightStore.entries.first(where: { $0.id == id }) {
                try await service.pushEntry(entry)
                nightStore.finishCloudWrite(key, write: number)
            } else {
                try await service.deleteEntry(id)
                nightStore.finishCloudWrite(key, write: number, deleted: true)
            }
        }
    }

    /// One write to the account through `push`.
    func send(_ write: @escaping (any CloudSyncService) async throws -> Void) {
        push { [service] in try await write(service) }
    }

    /// Called on every foreground once the phone's files are read. A suspended device may have
    /// missed incognito being turned on elsewhere, so shared-night writes are held again until
    /// a fresh pull succeeds (deletes still go out).
    func refreshOnForeground() {
        guard session.currentUserId != nil else { return }
        sharedNight.hasAppliedCloudData = false
        profileStats.foregrounded()
        session.refreshQuietly()
    }

    /// "Retry": pulls the account, then sends everything on this phone again, through the same
    /// queue as every other change, each record as it is when its turn comes. A tap while it
    /// runs starts nothing more; a write that still fails lights "Sync failed" again.
    func retrySync() {
        guard retry == nil else { return }
        session.syncFailed = false
        sharedNight.resend()
        retry = Task {
            defer { retry = nil }
            apply(await Self.pull(service, nights: nightStore))
            for event in nightStore.events { resend(.night(event.id)) }
            for entry in nightStore.entries { resend(.drink(entry.id)) }
            for key in nightStore.unsentDeletes { resend(key) }
            for type in catalog.customDrinkTypes { send { try await $0.pushDrinkType(type) } }
            for goal in challenges.challenges { send { try await $0.pushChallenge(goal) } }
            let current = profile.userProfile
            send { try await $0.pushProfile(current, explicitShareStats: false) }
        }
    }

    // Called after sign-in: merges cloud data into local storage without wiping local records.
    // `full`: after sign-in or launch, the profile stats are published once the account's
    // nights are merged (the merge releases the hold).
    func apply(_ data: FirebaseManager.PulledData, full: Bool = false) {
        if full { profileStats.held = true }
        guard isReady() else { return }
        let nights = nightStore.mergeCloudEvents(data.events, allIds: data.eventIds, fence: data.writeFence)
        let drinks = nightStore.mergeCloudEntries(data.entries, allIds: data.entryIds, fence: data.writeFence)
        for id in nights.deletedElsewhere { nightOps.nightDeletedElsewhere(id) }
        for event in nights.needsSending { resend(.night(event.id)) }
        for entry in drinks.needsSending { resend(.drink(entry.id)) }
        // Writes an earlier launch left unconfirmed (the app was closed offline): sent again,
        // or they would keep this phone's copy over every other device's for good.
        if data.succeeded {
            for key in nightStore.unconfirmedFromBefore { resend(key) }
        }
        // Nights added, edited or deleted on another device change the stats too.
        if nights.changed || drinks.changed || !nights.deletedElsewhere.isEmpty { profileStats.held = true }
        let incognitoChanged = nights.incognitoChanged

        catalog.mergeCloud(data.drinkTypes, inUse: Set(nightStore.entries.map(\.drinkTypeId)))
        challenges.mergeCloud(data.challenges)

        let sharedStatsBefore = profile.userProfile.shareStatsWithFriends
        if let cloud = data.profile {
            profile.mergeAccountCopy(cloud)
        } else if data.profileMissing {
            // Only when the server says the account has no profile yet. A read that
            // failed (offline right after a restart, say) proves nothing, and pushing
            // then would merge this phone's values over the account's real ones.
            send { [profile] in try await $0.pushProfile(profile.userProfile, explicitShareStats: false) }
        }
        // The switch changed on another phone: the doc follows it here too, once the
        // publish below runs.
        if profile.userProfile.shareStatsWithFriends != sharedStatsBefore { profileStats.held = true }

        coach.mergeCloud(data.coachReports)
        liveNight.refreshWaterReminder()
        // Releases any shared-night write held back until now, and deletes the shared
        // night if the merge just made it incognito. A failed or cache-only pull keeps writes
        // held (deletes still go out); refreshOnForeground/retrySync try again.
        if data.succeeded { sharedNight.hasAppliedCloudData = true }
        sharedNight.sync()
        if data.succeeded, let end = liveNight.idleEnd(cloudEvents: data.events, idleEndedIds: data.idleEndedIds) {
            nightOps.endEvent(end.eventId, at: end.at, how: end.how)
        }
        // A night another phone just made incognito comes out of the stats too.
        if incognitoChanged { profileStats.held = true }
        // A stats publish held for this merge (sign-in, launch, a stale foreground, or a
        // night ended before it) goes now. A failed pull keeps it held.
        if profileStats.held { profileStats.publish() }
    }
}

/// Runs the account writes one after another, each after the one before it has finished,
/// retries included.
@MainActor
final class CloudWriteQueue {
    private var last: Task<Void, Never>?

    func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = last
        last = Task {
            await previous?.value
            await work()
        }
    }

    /// Waits for every write enqueued so far. For tests.
    func drain() async {
        await last?.value
    }
}
