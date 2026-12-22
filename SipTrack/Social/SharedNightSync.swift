import Foundation

/// What to do with the shared night in Firestore after a change.
nonisolated enum SharedNightAction: Equatable {
    case write(SharedNight)
    case delete
    case none
}

/// Keeps `shared_nights/{uid}`, the night friends see, in step with this phone's nights, and
/// takes ended nights' copies off friends' feeds. `NightOperations` calls it after every change to a
/// night; the friends store tells it when there is a username. Privacy: an incognito night
/// can never produce a write.
@MainActor
final class SharedNightSync {
    /// Set by the friends store once the user has a username (`ProfileStatsPublisher.usernameChanged`).
    /// Until then nothing is shared.
    var hasUsername = false

    /// False until a successful server pull has been merged since launch, sign-in or the
    /// last foreground. Until then a local night can still say "not incognito" when
    /// another device already turned incognito on, so shared-night writes wait (deletes
    /// may go ahead).
    var hasAppliedCloudData = false

    /// Called when a write or delete still failed after its retries (`SessionStore.syncFailed`).
    var failed: () -> Void = {}

    /// What was last written to `shared_nights/{uid}`; nil after incognito so the whole
    /// night is re-sent when incognito turns off.
    private var lastSent: SharedNight?

    /// Bumped by every shared-night write/delete. `attempt` retries for seconds, so an
    /// older operation must not land after a newer one (a retried write recreating an
    /// incognito night, or a late ack overwriting `lastSent`).
    private var generation = 0

    private let nights: NightStore
    private let service: any FriendsPublishing

    /// Reads the account, the profile and the drink types from `nights.sources`.
    init(nights: NightStore, service: any FriendsPublishing) {
        self.nights = nights
        self.service = service
    }

    /// The night friends see: the active one, else the most recently ended one.
    func sharedEvent() -> NightEvent? {
        if let active = nights.activeEvent { return active }
        let uid = nights.sources.uid()
        return nights.events
            .filter { $0.userId == uid && $0.endTime != nil }
            .max { ($0.endTime ?? .distantPast) < ($1.endTime ?? .distantPast) }
    }

    /// Syncs the active night (or, with none active, the most recently ended one so its
    /// story is written once more with `ended_at`). Incognito deletes and never writes.
    func sync() {
        let event = sharedEvent()

        var night: SharedNight?
        if let event, !event.isIncognito {
            night = unexpiredNight(for: event)
        }

        switch Self.action(isIncognito: event?.isIncognito, night: night, lastSent: lastSent, hasUsername: hasUsername) {
        case .write(let toSend):
            // CloudSync.apply calls this again once the first pull is merged.
            guard hasAppliedCloudData else { return }
            generation &+= 1
            let gen = generation
            push {
                // Checked inside the retried closure, so a superseded write stops retrying.
                guard self.generation == gen else { return }
                try await self.service.writeSharedNight(toSend)
                guard self.generation == gen else { return }
                self.lastSent = toSend
            }
        case .delete:
            // Incognito on the shared night: it and its ended copy go.
            deleteRemotely(startedAt: event?.startTime)
        case .none:
            break
        }
    }

    /// "Retry" after a failed sync: the whole night is sent again.
    func resend() {
        lastSent = nil
        sync()
    }

    /// A night was deleted. Its ended copy goes whether or not it was still the shared
    /// night: an earlier night can still be on friends' feeds through it. When it was the
    /// shared night (`wasShared`, asked before the delete), the main doc goes too and the
    /// night before it takes its place.
    func nightDeleted(_ deleted: NightEvent?, wasShared: Bool) {
        if let deleted { deleteEndedCopy(of: deleted) }
        guard wasShared else { return }
        deleteRemotely(startedAt: deleted?.startTime)
        sync()
    }

    /// Before a new night replaces it in the main doc, makes sure the outgoing ended
    /// night's copy exists: its last write may never have gone out (ended before the
    /// first cloud pull was merged, or superseded). Writes only the copy, so it is
    /// idempotent, and is not tied to the generation so the new night's first sync
    /// cannot cancel it. Same conditions as a normal write: a username, cloud data
    /// merged (so a stale "not incognito" can't leak), not incognito, not expired.
    func ensureEndedCopy() {
        guard let event = sharedEvent(), event.endTime != nil, !event.isIncognito,
              event.userId == nights.sources.uid(), hasUsername, hasAppliedCloudData,
              let night = unexpiredNight(for: event) else { return }
        push { try await self.service.writeEndedSharedNight(night) }
    }

    /// Sign-out: stops any write still retrying and forgets what was sent and merged, so
    /// the next account starts clean.
    func signedOut() {
        hasUsername = false
        lastSent = nil
        generation &+= 1
        hasAppliedCloudData = false
    }

    /// Deletes `shared_nights/{uid}` and, given the night's start, that night's ended
    /// copy. Earlier nights' copies stay on friends' feeds.
    private func deleteRemotely(startedAt: Date?) {
        generation &+= 1
        let gen = generation
        lastSent = nil
        push {
            guard self.generation == gen else { return }
            try await self.service.deleteSharedNight(startedAt: startedAt)
        }
    }

    /// Takes one ended night's copy off friends' feeds. Not tied to the generation: a
    /// later write of another night must not cancel it.
    private func deleteEndedCopy(of event: NightEvent) {
        guard event.endTime != nil, event.userId == nights.sources.uid() else { return }
        let startedAt = event.startTime
        push { try await self.service.deleteEndedSharedNight(startedAt: startedAt) }
    }

    /// The night as friends see it; nil once expired (not worth writing: friends hide it).
    private func unexpiredNight(for event: NightEvent) -> SharedNight? {
        let log = nights.log(for: event)
        let drinkTypes = nights.sources.drinkTypes()
        let built = SharedNight.build(
            event: event, entries: log.entries, drinkTypes: drinkTypes,
            points: NightStats.timeline(log, drinkTypes: drinkTypes, profile: nights.sources.profile())
        )
        return built.expiresAt > Date() ? built : nil
    }

    private func push(_ operation: @escaping () async throws -> Void) {
        Task { if await !service.attempt(operation) { failed() } }
    }

    /// The decision on its own, from plain values. Privacy: an incognito night can never
    /// produce `.write`.
    /// - Parameters:
    ///   - isIncognito: the shared event's incognito flag; nil when there is no event.
    ///     Plain values only, so this stays free of the MainActor-isolated NightEvent.
    ///   - night: the freshly built shared night for the event.
    ///   - lastSent: what was last written successfully this session.
    ///   - hasUsername: false until the user has a social profile; nothing is written before that.
    nonisolated static func action(
        isIncognito: Bool?,
        night: SharedNight?,
        lastSent: SharedNight?,
        hasUsername: Bool
    ) -> SharedNightAction {
        guard let isIncognito else { return .none }
        // Incognito always deletes, with or without a username: `lastSent` is nil after
        // a relaunch even though a night may still be on the server.
        if isIncognito { return .delete }
        guard hasUsername, let night else { return .none }
        if night == lastSent { return .none }
        return .write(night)
    }
}
