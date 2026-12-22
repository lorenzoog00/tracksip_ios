import SwiftUI

/// The night at a glance, like the Lock Screen card: the BAC in its stage's colour, the
/// stage, the drinks, and one tap for a drink, water or the end of the night.
struct WatchHomeView: View {

    @ObservedObject var state = WatchState.shared
    @State private var showAddDrink = false
    @State private var showEndConfirm = false

    var body: some View {
        if state.hasActiveEvent {
            activeView
        } else {
            idleView
        }
    }

    // MARK: - No active event

    private var idleView: some View {
        VStack(spacing: 10) {
            Image(systemName: "wineglass.fill")
                .font(.system(size: 30))
                .foregroundStyle(Glance.textSecondary)

            Text("TrackSip")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Glance.textPrimary)

            if !state.isPhoneReachable {
                Text("iPhone not connected")
                    .font(.system(size: 10))
                    .foregroundStyle(Glance.textSecondary)
            }

            Button {
                state.startEvent()
            } label: {
                if state.isSending {
                    ProgressView()
                        .tint(Glance.background)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Start Night")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Glance.background)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Glance.textPrimary)
            .disabled(state.isSending || !state.isPhoneReachable)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Active event

    private var activeView: some View {
        let stage = state.stage
        return VStack(spacing: 0) {
            // Event name + live dot
            HStack(spacing: 5) {
                Circle()
                    .fill(Glance.success)
                    .frame(width: 6, height: 6)
                Text(state.eventName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Glance.textSecondary)
                    .lineLimit(1)
            }
            .padding(.bottom, 4)

            Text(BACFormat.percent(state.currentBAC))
                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(stage.color)
                .minimumScaleFactor(0.6)

            Text(stage.name.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .tracking(1.0)
                .foregroundStyle(stage.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.bottom, 6)

            HStack(spacing: 4) {
                Image(systemName: "wineglass.fill")
                    .font(.system(size: 11))
                Text(Glance.drinks(state.drinkCount))
                    .font(.system(size: 12))
            }
            .foregroundStyle(Glance.textSecondary)
            .padding(.bottom, 8)

            // Action buttons
            HStack(spacing: 6) {
                actionButton("plus", tint: Glance.textPrimary, prominent: true) { showAddDrink = true }
                actionButton("drop.fill", tint: Glance.water) { state.addWater() }
                actionButton("stop.fill", tint: Glance.danger) { showEndConfirm = true }
            }
        }
        .sheet(isPresented: $showAddDrink) {
            WatchAddDrinkView(state: state, isPresented: $showAddDrink)
        }
        .confirmationDialog("End night?", isPresented: $showEndConfirm) {
            Button("End Night", role: .destructive) { state.endEvent() }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func actionButton(_ symbol: String, tint: Color, prominent: Bool = false,
                              action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(prominent ? Glance.background : tint)
                .frame(maxWidth: .infinity)
        }
        .tint(tint)
        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
