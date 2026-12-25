import SwiftUI

// MARK: - The bar

/// The bar along the bottom of the tabs: Social · Nights · [centre] · Search · Settings, on a
/// floating capsule of glass. Drawn only from what it is given, so it can be drawn alone
/// (`TabBarScreenshotTests`); `AppTabBarHost` feeds it and acts on its taps.
struct AppTabBar: View {
    let selected: AppTab
    let nightRunning: Bool
    /// The stage my running night is at: the camera takes its colour. Nil with no night.
    let liveStage: IntoxicationStage?
    /// My avatar for Settings; a person glyph before a profile exists.
    let profile: FriendProfile?
    /// What came in since the activity bell was last opened (`ActivityStore.unseenCount`).
    let unseenActivity: Int
    let friendsOut: Bool
    /// The post-drink ring round the camera (`PhotoNudge`).
    let nudgesPhoto: Bool
    /// VoiceOver's hint on the centre: `AppTabBarCenter.cameraHint` on the camera,
    /// `AppTabBarCenterTap.createAccountHint` on the moon while signed out.
    let centerHint: String
    /// `ticked`: the lens already ticked onto the tab, during the slide that picked it.
    let onTap: (AppTab, _ ticked: Bool) -> Void
    let onCenter: () -> Void

    /// The centre's disc with no night running, in one place so it is a one-line change.
    static let startNightColor: Color = DSColor.accent

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic

    /// The finger on the bar, while it is down.
    @State private var touch: AppTabBarTouch?
    /// The mark has lifted into the lens, under the finger.
    @State private var lensUp = false
    @State private var barWidth: CGFloat = 0
    /// False again however the touch ends, a cancelled one included.
    @GestureState private var touching = false

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.social)
            tabButton(.home)
            centerButton
            tabButton(.search)
            tabButton(.settings)
        }
        .padding(.horizontal, AppTabBarLayout.rowPadding)
        .frame(height: AppTabBarLayout.height)
        // Behind the tabs, so the icon and the name under the lens stay sharp.
        .background(alignment: .leading) { mark }
        .dsGlass()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .contentShape(Rectangle())
        // The bar's only touch (`AppTabBarTouch`).
        .gesture(slide)
        .onChange(of: touching) { _, down in
            if !down { dropLens() }
        }
        .onChange(of: lensSlot) { old, new in
            // Only under a finger: let go, the lens goes back to the open tab in silence.
            guard old != nil, new != nil, touch != nil else { return }
            playHaptic(.selection)
            touch?.ticked = new
        }
        .padding(.horizontal, AppTabBarLayout.sideInset)
    }

    private var openSlot: Int { AppTabBarLayout.slot(of: selected) }

    /// The slot letting go would pick, or with no finger on the bar the open tab's.
    private var markSlot: Int { touch?.slot(open: openSlot, barWidth: barWidth) ?? openSlot }

    /// That slot while the lens is up: onto another, it ticks, and its tab reads as chosen.
    private var lensSlot: Int? { lensUp ? markSlot : nil }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                // Too far above the bar to pick anything: nothing stays lifted, lit or pressed.
                guard AppTabBarLayout.reaches(y: value.location.y) else { return dropLens(at: value.time) }
                var finger = touch.flatMap { $0.startX == value.startLocation.x ? $0 : nil }
                    ?? AppTabBarTouch(x: value.startLocation.x, at: value.time)
                finger.move(to: value.location.x)
                finger.followed = lensUp && finger.slid
                touch = finger
                // The pill lifts into the lens, and stays up until the finger is gone.
                guard !lensUp, finger.liftsLens(barWidth: barWidth, reduceMotion: reduceMotion) else { return }
                withAnimation(reduceMotion ? nil : DSMotion.snap) { lensUp = true }
            }
            .onEnded { value in letGo(value) }
    }

    private func letGo(_ value: DragGesture.Value) {
        var finger = touch ?? AppTabBarTouch(x: value.startLocation.x, at: value.time)
        finger.move(to: value.location.x)
        if AppTabBarLayout.reaches(y: value.location.y) {
            let speed = finger.speed(measured: value.velocity.width, at: value.time)
            let slot = finger.slot(open: openSlot, speed: speed, barWidth: barWidth)
            switch AppTabBarPick.pick(slot: slot, selected: selected,
                                      isTap: finger.isTap(at: value.time)) {
            case .tab(let tab): onTap(tab, finger.ticked == slot)
            case .center: onCenter()
            case .nothing: break
            }
        }
        dropLens(at: value.time)
    }

    /// The lens settles back into the pill on the open tab, once it has had the time to lift
    /// (`AppTabBarLayout.settleDelay`), however the touch ends. `touch` goes first and
    /// outside the animation: the mark moves to its tab on its own (`mark`), and inside it
    /// that move would take the place of the lens's wait.
    private func dropLens(at time: Date = .now) {
        let wait = touch.map { AppTabBarLayout.settleDelay(held: time.timeIntervalSince($0.startedAt)) } ?? 0
        touch = nil
        guard lensUp else { return }
        withAnimation(reduceMotion ? nil : DSMotion.settle.delay(wait)) { lensUp = false }
    }

    /// The middle of the mark along the bar: where the finger has it, or on the open tab.
    private var markX: CGFloat {
        guard lensUp, let touch else { return AppTabBarLayout.slotCenter(openSlot, barWidth: barWidth) }
        return touch.lensX(barWidth: barWidth)
    }

    /// The pill behind the open tab, which lifts into the lens under a finger: one shape that
    /// grows and moves, so the pill never goes for a lens to come up somewhere else. Until
    /// 1.0.43 they were two, the lens over the tabs, where its glass bent their names.
    @ViewBuilder
    private var mark: some View {
        if barWidth > 0 {
            AppTabBarLens(isUp: lensUp)
                .appTabBarMark(isLifted: lensUp, x: markX, barWidth: barWidth)
                // Close behind a finger it is under; otherwise the one move every selection makes.
                .animation(reduceMotion ? nil : touch?.followed == true ? DSMotion.follow : DSMotion.snap, value: markX)
        }
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let isSelected = tab == selected
        let litTab = AppTabBarLayout.litTab(lensSlot: lensSlot, selected: selected)
        let title = AppTabBarText.title(tab)
        return VStack(spacing: AppTabBarLayout.labelSpacing) {
            tabIcon(tab, selected: tab == litTab)
                .frame(height: AppTabBarLayout.iconSlot)
            if AppTabBarLayout.showsLabels(at: dynamicTypeSize) {
                name(title)
            }
        }
        .foregroundStyle(tab == litTab ? DSColor.textPrimary : DSColor.textSecondary)
        // A colour, not a movement: Reduce Motion keeps it.
        .animation(DSMotion.fade, value: litTab)
        // Grows with the lens over it; settling, it follows the lens down (`dropLens`).
        .scaleEffect(lensSlot == AppTabBarLayout.slot(of: tab) && !reduceMotion ? AppTabBarLayout.lensMagnification : 1)
        .animation(reduceMotion ? nil : DSMotion.snap, value: markSlot)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A button to VoiceOver and Voice Control; a finger goes through the bar's own touch.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppTabBarText.label(tab, unseenActivity: unseenActivity,
                                                friendsOut: friendsOut, nightRunning: nightRunning))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onTap(tab, false) }
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: AppTabBarText.symbol(tab))
        }
    }

    /// A slot's name on the tabs' line, up to xxxLarge (`AppTabBarLayout.showsLabels`).
    private func name(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private func tabIcon(_ tab: AppTab, selected isSelected: Bool) -> some View {
        if tab == .settings, let profile {
            // The size of the other tabs' icons, so it sits in the bar like them.
            DSAvatar(name: profile.username, colorHex: profile.avatarColor, photoURL: profile.photoURL, size: .small)
                .overlay {
                    Circle().strokeBorder(DSColor.textPrimary.opacity(isSelected ? 1 : 0.15),
                                          lineWidth: isSelected ? 2 : 1)
                }
                .opacity(isSelected ? 1 : 0.75)
        } else {
            Image(systemName: AppTabBarText.symbol(tab))
                .dsPictureFont(size: AppTabBarLayout.iconSize, weight: .semibold)
                .overlay(alignment: .topTrailing) { indicator(tab) }
        }
    }

    /// Social: the activity bell's count, or a green dot while a friend is out and nothing is
    /// new. Nothing drawn on the other tabs; Nights' VoiceOver label still says a night is
    /// running (`AppTabBarText.label`).
    @ViewBuilder
    private func indicator(_ tab: AppTab) -> some View {
        if tab == .social, unseenActivity > 0 {
            ActivityBadge(count: unseenActivity)
                .offset(x: 12, y: -6)
        // Only Social's "friends out". A running night of mine shows in the centre (the
        // camera), the pill and Nights' live card: a second green dot on Nights read the same
        // as Social's and meant something else.
        } else if tab == .social && friendsOut {
            Circle()
                .fill(DSColor.success)
                .frame(width: DSSize.dot, height: DSSize.dot)
                .offset(x: 5, y: -2)
        }
    }

    private var centerButton: some View {
        let center = AppTabBarCenter.for(nightRunning: nightRunning)
        let inputLabels: [String] = center == .camera ? [String(localized: "Take a photo"), String(localized: "Camera")] : [String(localized: "Start a night")]
        // The moon says what it does: it sits in the row like a tab, its name on the tabs'
        // line. The camera needs no words: a disc in the middle of the bar.
        let named = center == .startNight && AppTabBarLayout.showsLabels(at: dynamicTypeSize)
        let size = named ? AppTabBarLayout.namedCenterSize : AppTabBarLayout.centerSize
        return VStack(spacing: AppTabBarLayout.labelSpacing) {
            Image(systemName: center.symbol)
                .dsPictureFont(size: AppTabBarLayout.centerIconSize, weight: .semibold)
                .foregroundStyle(centerInk(center))
                .frame(width: size, height: size)
                .background(Circle().fill(centerFill(center)))
                // A new stage fades in; it does not move, so Reduce Motion keeps it.
                .animation(DSMotion.fade, value: liveStage?.name)
                // In the tabs' icon slot, growing upwards so the name stays level.
                .frame(height: named ? AppTabBarLayout.iconSlot : size, alignment: .bottom)
            if named {
                name(String(localized: "Start night"))
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .overlay {
            if center == .camera && nudgesPhoto {
                PhotoNudgeRing(pulses: !reduceMotion,
                               diameter: AppTabBarLayout.cameraRingSize,
                               pulseScale: AppTabBarLayout.cameraRingPulse)
                    .transition(.opacity)
            }
        }
        .animation(DSMotion.fade, value: nudgesPhoto)
        // As `HubCardPressStyle`, under a finger that hasn't lifted the lens: the disc and
        // its ring as one, in the first frame going down and eased back when let go.
        .opacity(pressesCenter ? 0.8 : 1)
        .scaleEffect(pressesCenter && !reduceMotion ? 0.96 : 1)
        .animation(pressesCenter ? nil : DSMotion.press, value: pressesCenter)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(center.label)
        .accessibilityHint(centerHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onCenter() }
        // Voice Control: "Tap Camera" as well as the full label.
        .accessibilityInputLabels(inputLabels)
        .accessibilityShowsLargeContentViewer {
            Label(center.label, systemImage: center.symbol)
        }
    }

    private var pressesCenter: Bool {
        !lensUp && touch != nil && markSlot == AppTabBarLayout.centerSlot
    }

    /// The camera in my night's stage colour (white where none is given); the moon amber.
    private func centerFill(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.color ?? DSColor.textPrimary) : Self.startNightColor
    }

    private func centerInk(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.onColor ?? DSColor.background) : DSColor.background
    }
}

extension View {
    /// The mark's place in the bar: the pill, its middle at `x` along the bar from the
    /// leading edge, scaled up into the lens. Scaled, never resized: SwiftUI animates the
    /// frame a shape is drawn in as one thing, and a new size settling after its wait
    /// (`dropLens`) while the move to a tab was under way threw the mark 35 pt past the tab.
    func appTabBarMark(isLifted: Bool, x: CGFloat, barWidth: CGFloat) -> some View {
        let pill = AppTabBarLayout.pillSize(barWidth: barWidth)
        return frame(width: pill.width, height: pill.height)
            .scaleEffect(AppTabBarLayout.markScale(lifted: isLifted, barWidth: barWidth))
            .offset(x: x - pill.width / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The mark's look: the pill at rest; lifted, clear Liquid Glass on iOS 26 and a light wash
/// before it.
struct AppTabBarLens: View {
    let isUp: Bool

    var body: some View {
        let pill = Capsule().fill(DSColor.textPrimary.opacity(isUp ? 0 : AppTabBarLayout.pillOpacity))
        if #available(iOS 26.0, *) {
            pill.glassEffect(isUp ? .clear : .identity, in: Capsule())
        } else {
            pill
                .background(DSColor.textPrimary.opacity(isUp ? 0.16 : 0), in: Capsule())
                .overlay(Capsule().strokeBorder(DSColor.textPrimary.opacity(isUp ? 0.35 : 0), lineWidth: DSSize.hairline))
        }
    }
}
