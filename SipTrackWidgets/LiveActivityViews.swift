import AppIntents
import SipTrackActivityKit
import SwiftUI

// The Live Activity's views, kept apart from its configuration so the app compiles them too
// (through its exception set in the project) and its tests can draw the card.
// Calm on purpose, like Strava's and Runna's lock-screen cards: one big number in the
// stage's colour, small labels, and the app's water blue and amber, nothing else.

/// The Lock Screen card. Laid out for reading at a glance on a dark lock screen: what you're
/// drinking, BAC, the night's counts and the buttons, in large type with nothing under
/// 13 pt. The lock screen caps the card at about 160 pt tall, so each row earns its height.
struct LiveActivityLockScreen: View {
    let state: SipTrackActivityAttributes.ContentState
    let eventName: String

    private var stageColor: Color { state.stageColor }
    private var barFill: Double { min(1.0, max(0.0, state.bac / 0.25)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // Rows 1-2 beside the camera: the circle sits top right, clear of the
            // drink buttons, big enough to hit first time with a thumb.
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    // Row 1 — what you're drinking (its time is by the bar). A lock-screen tap
                    // shows "Red Wine added" here for a few seconds instead.
                    HStack(spacing: 6) {
                        if let action = state.actionText {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text(action)
                                .font(.system(size: 16, weight: .semibold))
                                .lineLimit(1)
                        } else if let name = state.currentDrinkName, state.currentDrinkStartedAt != nil {
                            Image(systemName: state.currentDrinkSymbol ?? "wineglass.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text(name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        } else {
                            Image(systemName: "moon.stars.fill")
                                .font(.system(size: 14))
                            Text(eventName)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .foregroundStyle(stageColor)

                    // Row 2 — BAC (hero) with stage, drinks and hydration beside it.
                    HStack(alignment: .center, spacing: 0) {
                        HStack(alignment: .lastTextBaseline, spacing: 1) {
                            Text(BACFormat.text(state.bac))
                                .font(.liveNumber(46))
                                .foregroundStyle(stageColor)
                                .contentTransition(.numericText(value: state.bac))
                                .minimumScaleFactor(0.8)
                                .lineLimit(1)
                            Text("%")
                                .font(.liveNumber(20, .semibold))
                                .foregroundStyle(stageColor.opacity(0.6))
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(state.stageName.uppercased())
                                .font(.system(size: 14, weight: .heavy))
                                .tracking(1.0)
                                .foregroundStyle(stageColor)
                                .lineLimit(1)
                            HStack(spacing: 12) {
                                HStack(spacing: 4) {
                                    Image(systemName: "wineglass.fill").font(.system(size: 13))
                                    Text("\(state.drinkCount)")
                                        .font(.liveNumber(16))
                                        .contentTransition(.numericText(value: Double(state.drinkCount)))
                                }
                                .foregroundStyle(.white.opacity(0.85))
                                .accessibilityLabel(Glance.drinks(state.drinkCount))
                                if let balance = state.hydrationBalance {
                                    LiveActivityHydration(balance: balance, size: 16)
                                }
                            }
                        }
                    }
                }
                cameraButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            // Row 3 — the current drink's bar and how long it has been going: both
            // run on their own (ProgressView(timerInterval:) needs no updates). Falls back
            // to the BAC bar before the first drink.
            Group {
                if let started = state.currentDrinkStartedAt {
                    let minutes = Double(state.currentDrinkMinutes ?? 20)
                    HStack(spacing: 10) {
                        ProgressView(
                            timerInterval: started...started.addingTimeInterval(minutes * 60),
                            countsDown: false,
                            label: { EmptyView() },
                            currentValueLabel: { EmptyView() }
                        )
                        .progressViewStyle(.linear)
                        .tint(stageColor)
                        // Time with this drink, counting up on its own.
                        Text(started, style: .timer)
                            .font(.liveNumber(13, .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52, alignment: .trailing)
                    }
                } else {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.1)).frame(height: 4)
                            Capsule().fill(stageColor)
                                .frame(width: max(4, geo.size.width * barFill), height: 4)
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 10)

            // Row 4 — one-tap buttons: three drinks and water. The camera sits top
            // right, so the drinks keep enough width for names like "Gin & Tonic".
            HStack(spacing: 6) {
                ForEach(state.quickDrinks.prefix(3)) { drink in
                    drinkButton(drink)
                }
                LiveActivityWaterButton(eventId: state.eventId, iconSize: 17, height: 46, radius: 10)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func drinkButton(_ drink: SipTrackActivityAttributes.QuickDrink) -> some View {
        Button(intent: AddDrinkFromLiveActivityIntent(drinkTypeId: drink.id, eventId: state.eventId)) {
            VStack(spacing: 2) {
                Image(systemName: drink.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(stageColor)
                Text(drink.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .liveActivityTile(radius: 10)
        }
        .buttonStyle(.plain)
    }

    /// A plain glass circle, top right. Quiet so the BAC stays the loudest thing on
    /// the card; 44 pt so it is an easy target. For a while after a drink it turns amber
    /// with "Add photo" under it (`nudgesPhoto`): still, since a Live Activity can't run
    /// an animation. OpenNightCameraIntent brings the app forward and asks it for the
    /// camera; see the intent for why not a Link.
    private var cameraButton: some View {
        let nudged = state.nudgesPhoto
        return Button(intent: OpenNightCameraIntent(eventId: state.eventId)) {
            VStack(spacing: 2) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(nudged ? Color.black : Color.white)
                    .frame(width: 44, height: 44)
                    .background(nudged ? Glance.accent : Color.white.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(nudged ? Color.clear : Color.white.opacity(0.2), lineWidth: 0.75))
                if nudged {
                    Text("Add photo")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Glance.accent)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nudged ? "Add a photo" : "Take a photo")
    }
}

/// Glasses of water minus drinks, coloured like the in-app Hydration stat.
struct LiveActivityHydration: View {
    let balance: Int
    let size: CGFloat

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "drop.fill").font(.system(size: size - 2))
            Text(Glance.hydration(balance))
                .font(.liveNumber(size, .semibold))
                .contentTransition(.numericText(value: Double(balance)))
        }
        .foregroundStyle(Glance.hydrationColor(balance))
        .accessibilityLabel("Hydration \(balance)")
    }
}

/// One tap logs a glass of water, in the app's water blue.
struct LiveActivityWaterButton: View {
    let eventId: String
    let iconSize: CGFloat
    let height: CGFloat
    let radius: CGFloat

    var body: some View {
        Button(intent: AddWaterFromLiveActivityIntent(eventId: eventId)) {
            Image(systemName: "drop.fill")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Glance.water)
                .frame(width: 44, height: height)
                .liveActivityTile(fill: Glance.water.opacity(0.15), stroke: Glance.water.opacity(0.3), radius: radius)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add water")
    }
}

extension SipTrackActivityAttributes.ContentState {
    var stageColor: Color { Color(hex: stageColorHex) }

    /// "Add photo" on the camera buttons: checked against the time whenever the card
    /// draws, so it goes at the latest with the next update after it runs out.
    var nudgesPhoto: Bool {
        guard let until = photoNudgeUntil else { return false }
        return until > Date()
    }
}

extension View {
    /// A button's tile on the card: a faint fill and a hairline edge.
    func liveActivityTile(fill: Color = .white.opacity(0.1), stroke: Color = .white.opacity(0.12),
                          radius: CGFloat) -> some View {
        background(fill)
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(stroke, lineWidth: 0.5))
    }
}

extension Font {
    /// The card's numbers: rounded, with digits that keep their width as they change.
    static func liveNumber(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}
