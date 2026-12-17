import SwiftUI

/// Someone's profile: their photo, name and @username, then for a friend their stats and
/// their nights (live, or in the last 24 hours) as the feed shows them. Anyone else gets
/// Add friend, Accept or Requested, and a note that stats are for friends. Opened from the
/// Friends screens, a feed card's avatar or name, and the activity list. Reads their card
/// (and a friend's stats) once when opened, again on pull to refresh, and the stats again
/// on becoming friends.
struct FriendProfileScreen: View {
    @EnvironmentObject private var friends: FriendsStore
    @Environment(FriendProfileReads.self) private var reads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @StateObject private var coordinator = FriendActionCoordinator()
    @State private var state: FriendProfileState
    /// The night pushed by tapping a card.
    @State private var openedNight: FeedItem?
    @State private var confirmsCancel = false
    /// Why Find friends suggested them, for the mutual-friends line; nil from anywhere else.
    private let suggestion: PersonSuggestion.Reason?

    init(profile: FriendProfile, suggestion: PersonSuggestion.Reason? = nil) {
        _state = State(initialValue: FriendProfileState(profile: profile))
        self.suggestion = suggestion
    }

    private var profile: FriendProfile { state.profile }

    /// From the friends listener, so a request accepted while this is open (here or on
    /// their phone) switches to the friend's profile once the friendship is in.
    private var isFriend: Bool {
        friends.friends.contains { $0.uid == profile.uid }
    }

    var body: some View {
        // Every 30 seconds, so a night that ends or runs out of its 24 hours leaves.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                FriendProfileContent(
                    profile: profile,
                    relation: .of(isFriend: isFriend, rowState: friends.rowState(for: profile.uid)),
                    stats: state.statsDisplay,
                    mutualLine: FriendProfileState.mutualLine(suggestion),
                    nights: friends.feed.filter { $0.profile.uid == profile.uid },
                    now: context.date,
                    // Held from the tap until the listener shows the change, so no second tap.
                    isBusy: coordinator.isBusy(profile) || friends.pending.isPending(profile.uid),
                    onAdd: { add() },
                    onAccept: { accept() },
                    onCancel: { confirmsCancel = true },
                    onOpenNight: { openedNight = $0 }
                )
            }
        }
        .refreshable { await load() }
        .background(DSColor.background)
        .navigationTitle(Text(verbatim: "@\(profile.username)"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                moreMenu
            }
        }
        .friendActionDialogs(coordinator)
        .confirmationDialog("Cancel request?", isPresented: $confirmsCancel, titleVisibility: .visible) {
            Button("Cancel request", role: .destructive) { cancel() }
            Button("Keep request", role: .cancel) {}
        }
        .navigationDestination(isPresented: openedNightBinding) {
            if let openedNight {
                FriendNightView(item: openedNight)
                    .endsAboveAppTabBar()
            }
        }
        // Once when opened: coming back from their night does not read again.
        .task {
            guard !state.loaded else { return }
            await load()
        }
        // Just became friends: their stats can be read now, so read them.
        .onChange(of: isFriend) { _, nowFriend in
            guard nowFriend else { return }
            state.friendshipStarted()
            Task { await load() }
        }
        // Blocked from here: their profile does not stay on screen.
        .onChange(of: friends.blockedUidSet.contains(profile.uid)) { _, blocked in
            if blocked { dismiss() }
        }
    }

    /// Report and Block for anyone; Remove friend for a friend.
    private var moreMenu: some View {
        Menu {
            Button("Report") { coordinator.reportTarget = profile }
            Button("Block", role: .destructive) { coordinator.blockTarget = profile }
            if isFriend {
                Button("Remove friend", role: .destructive) { coordinator.removeTarget = profile }
            }
        } label: {
            Label("More options", systemImage: "ellipsis")
        }
        .disabled(coordinator.isBusy(profile))
    }

    private var openedNightBinding: Binding<Bool> {
        Binding(
            get: { openedNight != nil },
            set: { if !$0 { openedNight = nil } }
        )
    }

    // MARK: - Actions

    // The store flips the button at once; a failure flips it back and the coordinator
    // shows the error.

    private func add() {
        coordinator.run(profile, failure: "Couldn't send request") {
            try await friends.sendRequest(to: profile.uid)
        }
    }

    private func accept() {
        coordinator.run(profile, failure: "Couldn't accept request") {
            try await friends.respond(to: profile.uid, accept: true)
        }
    }

    private func cancel() {
        coordinator.run(profile, failure: "Couldn't cancel request") {
            try await friends.cancelRequest(to: profile.uid)
        }
    }

    // MARK: - Reading

    /// Their card and, for a friend, their stats, side by side.
    private func load() async {
        let uid = profile.uid
        let readsStats = isFriend
        // Taken out here, on the main actor: the two reads run beside it.
        let card = reads.publicProfile
        let stats = readsStats ? reads.stats : nil
        async let freshProfile = Self.readCard(card, uid: uid)
        async let freshStats = Self.readStats(stats, uid: uid)
        let (newProfile, statsRead) = await (freshProfile, freshStats)
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.8)) {
            state.apply(profile: newProfile, statsRead: statsRead)
        }
    }

    /// Nil when the read fails: the card shown stays.
    private nonisolated static func readCard(
        _ card: @Sendable (String) async throws -> FriendProfile?, uid: String
    ) async -> FriendProfile? {
        try? await card(uid)
    }

    /// Nil, with no read, when there is nothing to read: only a friend's stats are.
    private nonisolated static func readStats(
        _ stats: (@Sendable (String) async throws -> ProfileStats?)?, uid: String
    ) async -> Result<ProfileStats?, Error>? {
        guard let stats else { return nil }
        do {
            return .success(try await stats(uid))
        } catch {
            return .failure(error)
        }
    }
}

/// What a profile draws under the navigation bar, from values: the header, then a friend's
/// stats and nights, or for anyone else the button that adds them.
struct FriendProfileContent: View {
    private let profile: FriendProfile
    private let relation: FriendProfileRelation
    private let stats: FriendProfileState.StatsDisplay
    private let mutualLine: String?
    private let nights: [FeedItem]
    private let now: Date
    private let isBusy: Bool
    private let onAdd: () -> Void
    private let onAccept: () -> Void
    private let onCancel: () -> Void
    private let onOpenNight: (FeedItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - mutualLine: Why they were suggested, under the header of someone not yet a friend.
    ///   - nights: Their nights on the feed, any age; the ones past their 24 hours are left out.
    ///   - isBusy: A request to or from them is out: the button waits.
    ///   - onCancel: "Requested" was touched: ask before taking it back.
    init(profile: FriendProfile, relation: FriendProfileRelation,
         stats: FriendProfileState.StatsDisplay, mutualLine: String?,
         nights: [FeedItem], now: Date, isBusy: Bool,
         onAdd: @escaping () -> Void, onAccept: @escaping () -> Void,
         onCancel: @escaping () -> Void, onOpenNight: @escaping (FeedItem) -> Void) {
        self.profile = profile
        self.relation = relation
        self.stats = stats
        self.mutualLine = mutualLine
        self.nights = nights
        self.now = now
        self.isBusy = isBusy
        self.onAdd = onAdd
        self.onAccept = onAccept
        self.onCancel = onCancel
        self.onOpenNight = onOpenNight
    }

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            ProfileHeader(profile)
            if relation == .friend {
                VStack(spacing: 0) {
                    statsSection
                    nightsSection
                }
            } else {
                relationshipSection
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.top, DSSpacing.m)
        .padding(.bottom, DSSpacing.l)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Stats

    /// A spinner until the stats are read, then the numbers fade in.
    @ViewBuilder
    private var statsSection: some View {
        switch stats {
        case .loading:
            ProgressView()
                .tint(DSColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: DSSize.row * 2)
                .transition(.opacity)
        case .filled(let stats):
            filledStats(stats)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
        case .empty, .failed:
            VStack(spacing: 0) {
                DSSectionLabel("Stats")
                DSListGroup {
                    DSListRow(stats == .failed ? "Couldn't load stats" : "No stats yet",
                              subtitle: stats == .failed ? Text("Pull down to try again.") : nil,
                              subtitleLineLimit: nil, leading: {
                        DSIconTile(systemName: stats == .failed ? "wifi.exclamationmark" : "chart.bar.xaxis")
                    })
                }
            }
            .transition(.opacity)
        }
    }

    private func filledStats(_ stats: ProfileStats) -> some View {
        // No night in the last 90 days: no averages or favorite to show. A counted night has
        // a drink, so its average is above 0.
        let inWindow = (stats.avgDrinks ?? 0) > 0
        return VStack(alignment: .leading, spacing: 0) {
            DSSectionLabel("Stats")
            DSStatGrid {
                DSStatCell(value: stats.nights.formatted(),
                           label: stats.nights == 1 ? "Night logged" : "Nights logged")
                DSStatCell(value: Self.average(inWindow ? stats.avgDrinks : nil), label: "Drinks / night")
                DSStatCell(value: Self.average(inWindow ? stats.avgWater : nil), label: "Waters / night",
                           tone: .water)
                DSStatCell(value: (inWindow ? stats.favoriteDrink : nil) ?? "—", label: "Favorite drink")
            }
            Text("Averages and favorite from the last 90 days. On Tracksip since \(stats.memberSince.formatted(.dateTime.month(.wide).year())).")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DSSpacing.xxs)
                .padding(.top, DSSpacing.xs)
        }
    }

    /// "3.4", or "2" for 2.0; "—" with none.
    private static func average(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...1)))
    }

    // MARK: - Their nights

    /// Live first, then the last 24 hours, as the feed's cards, each opening the full night.
    private var nightsSection: some View {
        let sections = FeedOrdering.sections(nights, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            if !sections.live.isEmpty {
                DSSectionLabel("Live now")
                cards(sections.live)
            }
            if !sections.recent.isEmpty || sections.live.isEmpty {
                DSSectionLabel("Last 24 hours")
            }
            if sections.live.isEmpty && sections.recent.isEmpty {
                DSListGroup {
                    DSListRow("No nights in the last 24 hours", subtitleLineLimit: nil, leading: {
                        DSIconTile(systemName: "moon.zzz")
                    })
                }
            } else {
                cards(sections.recent)
            }
        }
    }

    /// No profile button on these cards: this is the profile.
    private func cards(_ items: [FeedItem]) -> some View {
        VStack(spacing: DSSpacing.s) {
            ForEach(items) { item in
                FeedPostCard(item: item, now: now, isMine: false, onOpenNight: { onOpenNight(item) })
            }
        }
    }

    // MARK: - Not friends

    /// Why Find friends suggested them, the button, and what a friend would see instead.
    private var relationshipSection: some View {
        VStack(spacing: DSSpacing.s) {
            if let mutualLine {
                Text(mutualLine)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            relationshipButton
            if relation == .accepted {
                loadingStats
            } else {
                DSListGroup {
                    DSListRow("Stats are for friends",
                              subtitle: Text(verbatim: "Add @\(profile.username) to see their stats."),
                              subtitleLineLimit: nil, leading: {
                        DSIconTile(systemName: "lock.fill")
                    })
                }
                .padding(.top, DSSpacing.xs)
            }
        }
    }

    @ViewBuilder
    private var relationshipButton: some View {
        switch relation {
        case .add:
            Button(action: onAdd) {
                Label("Add friend", systemImage: "person.badge.plus")
            }
            .buttonStyle(.dsPrimary)
            .disabled(isBusy)
        case .accept:
            Button(action: onAccept) {
                Label("Accept", systemImage: "person.crop.circle.badge.checkmark")
            }
            .buttonStyle(.dsPrimary)
            .disabled(isBusy)
        case .pending:
            // It asks first, so a stray tap does not take the request back.
            Button(action: onCancel) {
                Label("Requested", systemImage: "clock")
            }
            .buttonStyle(.dsSecondary)
            .disabled(isBusy)
            .accessibilityHint("Lets you cancel your request")
        case .accepted:
            // Accepted here, until the friends listener has it and the profile switches.
            Label("Friends", systemImage: "checkmark")
                .dsText(.headline)
                .foregroundStyle(DSColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: DSSize.button)
                .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        case .friend:
            EmptyView()
        }
    }

    /// Under "Friends" while the friends list catches up.
    private var loadingStats: some View {
        HStack(spacing: DSSpacing.xs) {
            ProgressView()
                .tint(DSColor.textSecondary)
            Text("Loading stats…")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DSSpacing.m)
        .accessibilityElement(children: .combine)
    }
}
