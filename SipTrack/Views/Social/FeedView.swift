import SwiftUI

/// Small formatters shared by the feed and the friend night screen.
enum FriendNightFormat {
    static func bac(_ value: Double) -> String {
        String(format: "%.3f", max(0, value))
    }

    /// "42m" or "3h 12m".
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "just now", "12m ago", "3h ago".
    static func ago(_ interval: TimeInterval) -> String {
        let minutes = wholeMinutes(interval)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }

    /// Whole minutes, 0 for negative or non-finite input, capped at 100 days so the
    /// Int conversion can never trap on a friend's bad data.
    nonisolated static func wholeMinutes(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        return Int(min(interval / 60, 144_000).rounded(.down))
    }

    static func drinkLabel(_ count: Int) -> String {
        count == 1 ? "1 drink" : "\(count) drinks"
    }

    /// Same icon keys as DrinkType; reuse its SF Symbol mapping.
    static func symbol(forIcon icon: String) -> String {
        DrinkType(
            id: "", name: "", defaultVolumeMl: 0, defaultAbv: 0, caloriesPerServing: 0,
            isPreset: false, icon: icon, colorHex: nil
        ).sfSymbol
    }
}

/// Small green dot that breathes while a night is live: it swells and dims while a
/// soft ring spreads out of it. Static under Reduce Motion.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(AppColors.success.opacity(pulsing ? 0 : 0.6), lineWidth: 1)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulsing ? 2.4 : 1)
            }
            Circle()
                .fill(AppColors.success)
                .frame(width: 8, height: 8)
                .scaleEffect(reduceMotion ? 1 : (pulsing ? 0.85 : 1))
                .opacity(reduceMotion ? 1 : (pulsing ? 0.45 : 1))
        }
        .frame(width: 8, height: 8)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// The night card (start a night, or the camera and + Drink), my own nights ("You"),
/// then friends' live nights and the last 24 hours of finished ones, each as a post card.
struct FeedView: View {
    @EnvironmentObject var friends: FriendsStore
    /// Opens the same search destination as the toolbar magnifier.
    let onAddFriend: () -> Void
    /// True while this feed has its own thread sheet up, a night or profile pushed, or
    /// the night card's sheet or camera up, so SocialRootView knows a pushed thread
    /// can't present over it directly.
    @Binding var isCovered: Bool

    /// The night whose comment sheet is up.
    @State private var thread: NightKey?
    /// That night's owner, for the sheet's title and mention suggestions.
    @State private var threadOwnerName = ""
    /// The night pushed by tapping a card's body.
    @State private var openedNight: FeedItem?
    /// The friend whose profile was pushed by tapping a card's avatar or name.
    @State private var openedProfile: FriendProfile?
    /// The night card has its new-night sheet, + Drink sheet or camera up.
    @State private var hubCardCovered = false
    /// The night card's camera, opened by its own button or the invitation's "Take photo".
    @State private var hubCamera: CameraRequest?
    /// The photo invitation after a drink added from the night card.
    @State private var photoPrompt: PhotoPromptRequest?
    /// Any open reaction picker; closed by a scroll or a tap elsewhere in the feed.
    @ObservedObject private var pickerFocus = ReactionPickerFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isCovered: Binding<Bool>, onAddFriend: @escaping () -> Void) {
        self._isCovered = isCovered
        self.onAddFriend = onAddFriend
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let sections = FeedOrdering.sections(friends.feed, now: now)
            // My nights on top: live first, then ended, newest end first.
            let mySections = FeedOrdering.sections(friends.myNights, now: now)
            let mine = mySections.live + mySections.recent
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Start a night, or once one is on: the camera and + Drink. Outside the
                    // lazy stack so it is never unloaded while scrolled away: the
                    // invitation opens its camera from anywhere in the feed.
                    HubNightCard(
                        onDrinkLogged: { drink, night in
                            photoPrompt = PhotoPromptRequest(
                                drinkName: drink.name,
                                eventId: night.id,
                                incognito: night.isIncognito
                            )
                        },
                        cameraRequest: $hubCamera,
                        onCoveredChange: { hubCardCovered = $0 }
                    )
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(mine) { item in
                            card(item, now: now, isMine: true)
                        }
                        if friends.friends.isEmpty {
                            emptyFriends
                        } else if sections.live.isEmpty && sections.recent.isEmpty {
                            Text("No nights from your friends in the last 24 hours.")
                                .font(.subheadline)
                                .foregroundStyle(AppColors.textSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        } else {
                            if !sections.live.isEmpty {
                                header("Live now")
                                ForEach(sections.live) { item in
                                    card(item, now: now, isMine: false)
                                }
                            }
                            if !sections.recent.isEmpty {
                                header("Last 24 hours")
                                ForEach(sections.recent) { item in
                                    card(item, now: now, isMine: false)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                // Only while a picker is open, so normal taps are untouched. Buttons and the
                // reaction gestures inside the cards take precedence over this one.
                .gesture(
                    TapGesture().onEnded { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) },
                    including: pickerFocus.isOpen ? .all : .subviews
                )
            }
            .onScrollPhaseChange { _, phase in
                if phase.isScrolling { ReactionPickerFocus.dismiss(reduceMotion: reduceMotion) }
            }
        }
        // Over the feed and under RootView's notices, which it waits for.
        .overlay {
            PhotoPromptOverlay(request: $photoPrompt) { request in
                hubCamera = CameraRequest(eventId: request.eventId)
            }
        }
        .navigationDestination(isPresented: openedNightBinding) {
            if let openedNight {
                FriendNightView(item: openedNight)
            }
        }
        .navigationDestination(isPresented: openedProfileBinding) {
            if let openedProfile {
                FriendProfileView(profile: openedProfile)
            }
        }
        .sheet(item: $thread) { key in
            NightThreadSheet(key: key, ownerName: threadOwnerName)
        }
        .onAppear(perform: reportCovered)
        .onChange(of: thread) { _, _ in reportCovered() }
        .onChange(of: openedNight?.id) { _, _ in reportCovered() }
        .onChange(of: openedProfile?.uid) { _, _ in reportCovered() }
        .onChange(of: hubCardCovered) { _, covered in
            // The night card's camera or another + Drink replaces the invitation; a new
            // drink brings a new one.
            if covered, photoPrompt != nil { photoPrompt = nil }
            reportCovered()
        }
    }

    private func reportCovered() {
        let covered = thread != nil || openedNight != nil || openedProfile != nil || hubCardCovered
        if isCovered != covered { isCovered = covered }
    }

    private func card(_ item: FeedItem, now: Date, isMine: Bool) -> some View {
        FeedPostCard(
            item: item,
            now: now,
            isMine: isMine,
            onOpenThread: {
                threadOwnerName = item.profile.username
                thread = NightKey(owner: item.profile.uid, night: item.night)
            },
            onOpenNight: { openedNight = item },
            // My own night has no profile to open: its avatar opens the night.
            onOpenProfile: isMine ? nil : { openedProfile = item.profile }
        )
    }

    private var openedNightBinding: Binding<Bool> {
        Binding(
            get: { openedNight != nil },
            set: { if !$0 { openedNight = nil } }
        )
    }

    private var openedProfileBinding: Binding<Bool> {
        Binding(
            get: { openedProfile != nil },
            set: { if !$0 { openedProfile = nil } }
        )
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppColors.textSecondary)
            .textCase(.uppercase)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyFriends: some View {
        VStack {
            Button(action: onAddFriend) {
                Text("Add a friend")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 16)
                    .background(AppColors.accent, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}
