import SwiftUI

/// The night at a glance, like the Lock Screen card: the BAC in its stage's colour, the
/// stage, the drinks, and one tap for a drink, water or the end of the night.
struct WatchHomeView: View {

    @ObservedObject var state = WatchState.shared
    @State private var showAddDrink = false
    @State private var showEndConfirm = false
    /// The iPhone has just logged a glass: the water button shows a check for a moment.
    @State private var waterAdded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the check stays on the water button.
    private static let checkTime = Duration.seconds(1)

    var body: some View {
        // A stack, so the two cross-fade in the same place.
        ZStack {
            if state.hasActiveEvent {
                activeView.transition(.opacity)
            } else {
                idleView.transition(.opacity)
            }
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

            if state.isPhoneReachable == false {
                Text("iPhone not connected")
                    .font(.system(size: 10))
                    .foregroundStyle(Glance.textSecondary)
            }

            Button {
                state.startEvent()
            } label: {
                if state.sending == .startNight {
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
            .disabled(state.isSending || state.isPhoneReachable != true)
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
                .contentTransition(roll(to: state.currentBAC))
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
                    .contentTransition(roll(to: Double(state.drinkCount)))
            }
            .foregroundStyle(Glance.textSecondary)
            .padding(.bottom, 8)

            // Action buttons
            HStack(spacing: 6) {
                actionButton("plus", tint: Glance.textPrimary, prominent: true) { showAddDrink = true }
                actionButton(waterAdded ? "checkmark" : "drop.fill", tint: Glance.water,
                             waiting: state.sending == .addWater) {
                    withAnimation(WatchState.change) { waterAdded = false }
                    state.addWater { waterAdded = true }
                }
                actionButton("stop.fill", tint: Glance.danger, waiting: isEnding) { showEndConfirm = true }
            }
            .disabled(state.isSending)
        }
        .task(id: waterAdded) {
            guard waterAdded else { return }
            try? await Task.sleep(for: Self.checkTime)
            if !Task.isCancelled { withAnimation(WatchState.change) { waterAdded = false } }
        }
        .sheet(isPresented: $showAddDrink) {
            WatchAddDrinkView(state: state, isPresented: $showAddDrink)
        }
        .confirmationDialog("End night?", isPresented: $showEndConfirm) {
            Button("End Night", role: .destructive) { state.endEvent() }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// A number rolls to its new value; under Reduce Motion it fades.
    private func roll(to value: Double) -> ContentTransition {
        reduceMotion ? .opacity : .numericText(value: value)
    }

    /// End Night was confirmed and the iPhone has not answered yet.
    private var isEnding: Bool {
        if case .endNight? = state.sending { return true }
        return false
    }

    /// `waiting` puts a spinner in the symbol's place, over it so the button keeps its size.
    @ViewBuilder
    private func actionButton(_ symbol: String, tint: Color, prominent: Bool = false, waiting: Bool = false,
                              action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(prominent ? Glance.background : tint)
                .contentTransition(.opacity)
                .opacity(waiting ? 0 : 1)
                .frame(maxWidth: .infinity)
                .overlay {
                    if waiting { ProgressView().controlSize(.mini) }
                }
        }
        .tint(tint)
        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
