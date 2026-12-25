import ActivityKit
import AppIntents
import SipTrackActivityKit
import SwiftUI
import WidgetKit

// The card and its buttons are in LiveActivityViews.swift; here is what only the widget
// draws: the Dynamic Island, compact like Strava's and WHOOP's, the number in the stage's colour.
struct SipTrackLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SipTrackActivityAttributes.self) { context in
            LiveActivityLockScreen(state: context.state, eventName: context.attributes.eventName)
                .activityBackgroundTint(Glance.background)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(BACFormat.percent(context.state.bac))
                            .font(.liveNumber(28))
                            .contentTransition(.numericText(value: context.state.bac))
                            .foregroundStyle(context.state.stageColor)
                        Text(context.state.stageName.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(context.state.stageColor.opacity(0.7))
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(context.state.drinkCount)")
                            .font(.liveNumber(24))
                            .contentTransition(.numericText(value: Double(context.state.drinkCount)))
                            .foregroundStyle(.white)
                        Text(context.state.drinkCount == 1 ? "drink" : "drinks")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.4))
                        if let balance = context.state.hydrationBalance {
                            LiveActivityHydration(balance: balance, size: 10)
                        }
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 6) {
                        ForEach(context.state.quickDrinks.prefix(3)) { drink in
                            islandDrinkButton(drink: drink, eventId: context.state.eventId)
                        }
                        LiveActivityWaterButton(eventId: context.state.eventId, iconSize: 14, height: 38, radius: 8)
                        islandCameraButton(eventId: context.state.eventId, nudged: context.state.nudgesPhoto)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(context.state.stageColor)
                        .frame(width: 5, height: 5)
                    Text(BACFormat.text(context.state.bac))
                        .font(.liveNumber(12))
                        .contentTransition(.numericText(value: context.state.bac))
                        .foregroundStyle(context.state.stageColor)
                }
            } compactTrailing: {
                HStack(spacing: 2) {
                    Image(systemName: "wineglass.fill")
                        .font(.system(size: 9))
                    Text("\(context.state.drinkCount)")
                        .font(.liveNumber(12))
                        .contentTransition(.numericText(value: Double(context.state.drinkCount)))
                }
                .foregroundStyle(context.state.stageColor)
            } minimal: {
                Circle()
                    .fill(context.state.stageColor)
                    .frame(width: 8, height: 8)
            }
            .contentMargins(.horizontal, 10, for: .expanded)
            .contentMargins(.top, 8, for: .expanded)
        }
    }

    // Button(intent:) runs the intent in the background, so one tap logs the
    // drink without opening the app (the old Link opened it every time).
    private func islandDrinkButton(drink: SipTrackActivityAttributes.QuickDrink, eventId: String) -> some View {
        Button(intent: AddDrinkFromLiveActivityIntent(drinkTypeId: drink.id, eventId: eventId)) {
            HStack(spacing: 4) {
                Image(systemName: drink.symbol)
                    .font(.system(size: 13, weight: .medium))
                Text(drink.name)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .liveActivityTile(radius: 8)
        }
        .buttonStyle(.plain)
    }

    // OpenNightCameraIntent brings the app forward (after unlock) and asks it for the
    // camera; see the intent for why this is not a Link.
    /// Amber with a black camera for a while after a drink (`nudgesPhoto`).
    private func islandCameraButton(eventId: String, nudged: Bool) -> some View {
        Button(intent: OpenNightCameraIntent(eventId: eventId)) {
            Image(systemName: "camera.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(nudged ? Color.black : Color.white)
                .frame(width: 44, height: 38)
                .liveActivityTile(fill: nudged ? Glance.accent : .white.opacity(0.12),
                                  stroke: nudged ? .clear : .white.opacity(0.2), radius: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nudged ? "Add a photo" : "Take a photo")
    }
}
