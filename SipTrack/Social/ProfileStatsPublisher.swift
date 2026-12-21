import Foundation

/// Keeps `profile_stats/{uid}`, the stats card friends see, in step with this phone's nights
/// and the "Show my stats to friends" switch. Shares when the shared night does: with a
/// username, and once a server pull is merged (`SharedNightSync`). Never blocks: every write
/// and delete runs in a Task, and nothing awaits it.
@MainActor
final class ProfileStatsPublisher {
    /// A publish waiting for a server pull to be merged. Released in `CloudSync.apply`.
    var held = false

    /// What this session last wrote, or is writing, to `profile_stats/{uid}`. Nil before
    /// the first write, after a failed write or a delete, and after sign-out, so the
    /// next publish writes again.
    private var last: ProfileStats?
    /// True once a delete went out this session with nothing written since. While
    /// sharing is off, the next publish deletes again until one does (a failed delete,
    /// or a doc another phone wrote, is caught at the next launch or sign-in).
    private var deleted = false
    /// Bumped by every profile-stats write and delete, and on sign-out. `attempt` retries
    /// for seconds, so a superseded write must not land after the delete that replaced
    /// it, or after sign-out.
    private var generation = 0
    /// When the stats were last computed (written or found unchanged).
    private var checkedAt: Date?

    private let nights: NightStore
    private let sharedNight: SharedNightSync
    private let service: any FriendsPublishing

    /// Reads the account, the profile and the drink types from `nights.sources`.
    init(nights: NightStore, sharedNight: SharedNightSync, service: any FriendsPublishing) {
        self.nights = nights
        self.sharedNight = sharedNight
        self.service = service
    }

    /// "Show my stats to friends" was just saved (`ProfileStore.setShareStatsWithFriends`).
    /// Off deletes `profile_stats/{uid}` and stops publishing; on publishes now.
    func shareStatsChanged(_ on: Bool) {
        guard let uid = nights.sources.uid() else { return }
        if on {
            publish()
        } else {
            deleteRemotely(uid: uid)
        }
    }

    /// Told by the friends store each time my profile answers. Until there is a username
    /// nothing is shared; the stats are published as soon as there is one.
    func usernameChanged(_ hasUsername: Bool) {
        let had = sharedNight.hasUsername
        sharedNight.hasUsername = hasUsername
        if hasUsername, !had { publish() }
    }

    /// The app came to the front. The 90-day window moves with the clock: stats a day old
    /// are recomputed once the next pull is merged (and written only if a value changed).
    func foregrounded(now: Date = Date()) {
        if Self.isStale(checkedAt: checkedAt, now: now) { held = true }
    }

    /// Recomputes the stats friends see from this phone's nights and writes them if a
    /// value changed. With sharing off it only makes sure the doc is gone.
    func publish() {
        guard let uid = nights.sources.uid() else { return }
        let enabled = nights.sources.profile().shareStatsWithFriends
        guard enabled else {
            // Deleting early is always safe, so a delete doesn't wait for the pull.
            held = false
            if !deleted { deleteRemotely(uid: uid) }
            return
        }
        // Like the shared night: nothing is shared before a username (`usernameChanged`
        // publishes once there is one).
        guard sharedNight.hasUsername else { return }
        // Held, like shared-night writes, until a server pull is merged. Until then this
        // phone's "on" may be stale (a new phone or a reinstall says on before the
        // account's off arrives), a night another phone made incognito can still look
        // public here, and a new install has no nights yet and would publish zeros.
        guard sharedNight.hasAppliedCloudData else {
            held = true
            return
        }
        guard let memberSince = service.accountCreationDate() else { return }
        held = false
        let now = Date()
        checkedAt = now
        let summaries = NightSummary.summaries(
            events: nights.events, entries: nights.entries, waterEntries: nights.waterEntries,
            drinkTypes: nights.sources.drinkTypes(), userId: uid
        )
        let stats = ProfileStats.compute(nights: summaries, memberSince: memberSince, now: now)
        guard Self.shouldWrite(new: stats, last: last, enabled: enabled) else { return }

        generation &+= 1
        let gen = generation
        last = stats
        deleted = false
        Task {
            let ok = await service.attempt {
                // Checked inside the retried closure, so a superseded write stops retrying.
                guard self.generation == gen else { return }
                try await self.service.writeProfileStats(stats, uid: uid)
            }
            // Not written: the next publish tries again.
            if !ok, self.generation == gen { self.last = nil }
        }
    }

    /// Sign-out: stops any write or delete still retrying and forgets what was sent, so
    /// the next account starts clean.
    func signedOut() {
        generation &+= 1
        last = nil
        deleted = false
        checkedAt = nil
        held = false
    }

    private func deleteRemotely(uid: String) {
        generation &+= 1
        let gen = generation
        last = nil
        deleted = true
        held = false
        Task {
            let ok = await service.attempt {
                guard self.generation == gen else { return }
                try await self.service.deleteProfileStats(uid: uid)
            }
            // Still owed: the next publish deletes again.
            if !ok, self.generation == gen { self.deleted = false }
        }
    }

    /// Off never writes (the caller deletes the doc instead). Otherwise only a change is
    /// written: `ProfileStats` has no `updated_at`, so equal stats mean nothing changed.
    nonisolated static func shouldWrite(new: ProfileStats, last: ProfileStats?, enabled: Bool) -> Bool {
        guard enabled else { return false }
        return new != last
    }

    /// True when the stats were never computed this session, or a day or more ago.
    nonisolated static func isStale(checkedAt: Date?, now: Date) -> Bool {
        guard let checkedAt else { return true }
        return now.timeIntervalSince(checkedAt) >= ProfileStats.refreshInterval
    }
}
