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
    let onTap: (AppTab) -> Void
    let onCenter: () -> Void

    /// The centre's disc with no night running, in one place so it is a one-line change.
    static let startNightColor: Color = DSColor.accent

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic
    /// What the lens waits on (`lensHold`, `lensLanding`).
    @Environment(\.clock) private var clock

    /// The finger on the bar, while it is down.
    @State private var touch: AppTabBarTouch?
    /// The pill has lifted into the lens, under the finger.
    @State private var lensUp = false
    @State private var lensTimer: Task<Void, Never>?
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
        .background(alignment: .leading) { pill }
        .dsGlass()
        .overlay(alignment: .leading) { lens }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .contentShape(Rectangle())
        // The bar's only touch (`AppTabBarTouch`).
        .gesture(slide)
        .onChange(of: touching) { _, down in
            if !down { dropLens() }
        }
        .onChange(of: lensSlot) { old, new in
            if old != nil, new != nil { playHaptic(.selection) }
        }
        .padding(.horizontal, AppTabBarLayout.sideInset)
    }

    /// The slot under the lens, while it is up.
    private var lensSlot: Int? {
        lensUp ? touch?.slot(open: openSlot, barWidth: barWidth) : nil
    }

    private var openSlot: Int {
        AppTabBarLayout.slot(of: selected)
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if touch?.startX == value.startLocation.x {
                    touch?.move(to: value.location.x)
                    if touch?.slid == true { raiseLens() }
                } else {
                    touchDown(value)
                }
            }
            .onEnded { value in letGo(value) }
    }

    /// On a tab the pill lifts into the lens and comes to the finger straight away. The centre
    /// is an action, not a tab to rest on: the lens waits for a hold or a slide.
    private func touchDown(_ value: DragGesture.Value) {
        var finger = AppTabBarTouch(x: value.startLocation.x, at: value.time)
        finger.move(to: value.location.x)
        touch = finger
        lensTimer?.cancel()
        guard isOverCenter(finger), !finger.slid else {
            raiseLens()
            return
        }
        lensTimer = Task { @MainActor [clock] in
            try? await clock.sleep(for: .seconds(AppTabBarLayout.lensHold))
            if !Task.isCancelled { raiseLens() }
        }
    }

    private func raiseLens() {
        guard !lensUp else { return }
        lensTimer?.cancel()
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
            lensUp = true
        }
    }

    private func letGo(_ value: DragGesture.Value) {
        var finger = touch ?? AppTabBarTouch(x: value.startLocation.x, at: value.time)
        finger.move(to: value.location.x)
        if AppTabBarLayout.reaches(y: value.location.y) {
            let speed = finger.speed(measured: value.velocity.width, at: value.time)
            let slot = finger.slot(open: openSlot, speed: speed, barWidth: barWidth)
            switch AppTabBarPick.pick(slot: slot, selected: selected,
                                      isTap: finger.isTap(at: value.time)) {
            case .tab(let tab): onTap(tab)
            case .center: onCenter()
            case .nothing: break
            }
        }
        dropLens()
    }

    /// The lens glides to the open tab and settles back into the pill there. Also when the
    /// touch is cut off.
    private func dropLens() {
        lensTimer?.cancel()
        lensTimer = nil
        touch = nil
        guard lensUp else { return }
        if reduceMotion {
            lensUp = false
            return
        }
        lensTimer = Task { @MainActor [clock] in
            try? await clock.sleep(for: .seconds(AppTabBarLayout.lensLanding))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { lensUp = false }
        }
    }

    /// Where the pill or the lens is along the bar: under the finger, or on the open tab.
    private var markX: CGFloat {
        if lensUp, let touch { return touch.x }
        return AppTabBarLayout.slotCenter(openSlot, barWidth: barWidth)
    }

    /// Close behind the finger, then a soft settle onto the tab.
    private var markAnimation: Animation? {
        if reduceMotion { return nil }
        return lensUp && touch != nil
            ? Animation.interactiveSpring(response: 0.18, dampingFraction: 0.86)
            : Animation.spring(response: 0.35, dampingFraction: 0.78)
    }

    /// Behind the open tab at rest; it lifts into the lens under a finger.
    @ViewBuilder
    private var pill: some View {
        if barWidth > 0 {
            let size = AppTabBarLayout.pillSize(barWidth: barWidth)
            Capsule()
                .fill(DSColor.textPrimary.opacity(AppTabBarLayout.pillOpacity))
                .frame(width: size.width, height: size.height)
                .opacity(lensUp ? 0 : 1)
                .offset(x: markX - size.width / 2)
                .animation(markAnimation, value: markX)
        }
    }

    /// The glass drop that follows the finger.
    @ViewBuilder
    private var lens: some View {
        if barWidth > 0 {
            AppTabBarLensPlace(isUp: lensUp, fingerX: markX, barWidth: barWidth) {
                Color.clear.modifier(AppTabBarLens())
            }
            .animation(markAnimation, value: markX)
        }
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let isSelected = tab == selected
        let title = AppTabBarText.title(tab)
        let traits: AccessibilityTraits = isSelected ? [.isButton, .isSelected] : [.isButton]
        return VStack(spacing: AppTabBarLayout.labelSpacing) {
            tabIcon(tab, selected: isSelected)
                .frame(height: AppTabBarLayout.iconSlot)
            if AppTabBarLayout.showsLabels(at: dynamicTypeSize) {
                name(title)
            }
        }
        .foregroundStyle(isSelected ? DSColor.textPrimary : DSColor.textSecondary)
        .scaleEffect(lensSlot == AppTabBarLayout.slot(of: tab) ? 1.18 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: lensSlot)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A button to VoiceOver and Voice Control; a finger goes through the bar's own touch.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppTabBarText.label(tab, unseenActivity: unseenActivity,
                                                friendsOut: friendsOut, nightRunning: nightRunning))
        .accessibilityAddTraits(traits)
        .accessibilityAction { onTap(tab) }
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
                .animation(.easeInOut(duration: 0.6), value: liveStage?.name)
                // In the tabs' icon slot, growing upwards so the name stays level.
                .frame(height: named ? AppTabBarLayout.iconSlot : size, alignment: .bottom)
            if named {
                name(String(localized: "Start night"))
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        // As `HubCardPressStyle`, under a finger that hasn't lifted the lens.
        .opacity(pressesCenter ? 0.8 : 1)
        .scaleEffect(pressesCenter && !reduceMotion ? 0.96 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: pressesCenter)
        .overlay {
            if center == .camera && nudgesPhoto {
                PhotoNudgeRing(pulses: !reduceMotion,
                               diameter: AppTabBarLayout.cameraRingSize,
                               pulseScale: AppTabBarLayout.cameraRingPulse)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: nudgesPhoto)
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
        guard !lensUp, let touch else { return false }
        return isOverCenter(touch)
    }

    private func isOverCenter(_ finger: AppTabBarTouch) -> Bool {
        AppTabBarLayout.slot(at: finger.x, barWidth: barWidth) == AppTabBarLayout.centerSlot
    }

    /// The camera in my night's stage colour (white where none is given); the moon amber.
    private func centerFill(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.color ?? DSColor.textPrimary) : Self.startNightColor
    }

    private func centerInk(_ center: AppTabBarCenter) -> Color {
        center == .camera ? (liveStage?.onColor ?? DSColor.background) : DSColor.background
    }
}

/// Keeps the lens under the finger, along the bar from its leading edge. The place moves with
/// an offset, and the lens comes and goes inside it: the offset inside the transition scaled
/// with it, so the lens slid in from the bar's left end, and an alignment guide there did
/// nothing, so the lens never left Social (1.0.22).
struct AppTabBarLensPlace<Lens: View>: View {
    let isUp: Bool
    let fingerX: CGFloat
    let barWidth: CGFloat
    @ViewBuilder let lens: () -> Lens

    var body: some View {
        let size = AppTabBarLayout.lensSize(barWidth: barWidth)
        ZStack {
            if isUp {
                lens()
                    .frame(width: size.width, height: size.height)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(x: AppTabBarLayout.lensX(at: fingerX, barWidth: barWidth))
        .allowsHitTesting(false)
    }
}

/// The lens over the bar: clear Liquid Glass on iOS 26, a light wash before it.
struct AppTabBarLens: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear, in: Capsule())
        } else {
            content
                .background(DSColor.textPrimary.opacity(0.16), in: Capsule())
                .overlay(Capsule().strokeBorder(DSColor.textPrimary.opacity(0.35), lineWidth: DSSize.hairline))
        }
    }
}
