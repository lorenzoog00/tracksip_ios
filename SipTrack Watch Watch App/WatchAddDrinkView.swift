import SwiftUI

struct WatchAddDrinkView: View {

    @ObservedObject var state: WatchState
    @Binding var isPresented: Bool
    /// The drink the iPhone has just logged: its row shows the check, and the list closes.
    @State private var lastAdded: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the check stays up before the list closes.
    private static let checkTime = Duration.milliseconds(400)

    var body: some View {
        NavigationStack {
            List(state.drinkTypes) { drink in
                Button {
                    // The list is closing on the drink just added.
                    guard lastAdded == nil else { return }
                    state.addDrink(drinkTypeId: drink.id) { lastAdded = drink.id }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: drink.icon)
                            .font(.system(size: 16))
                            .foregroundStyle(state.stage.color)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(drink.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Glance.textPrimary)
                            Text(String(format: "%.1f%%", drink.abv))
                                .font(.system(size: 11))
                                .foregroundStyle(Glance.textSecondary)
                        }

                        progressMark(for: drink)
                    }
                    .padding(.vertical, 2)
                }
                .disabled(state.isSending)
                .listRowBackground(Glance.surface)
            }
            .listStyle(.plain)
            .navigationTitle("Add Drink")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: lastAdded) {
            guard lastAdded != nil else { return }
            try? await Task.sleep(for: Self.checkTime)
            if !Task.isCancelled { isPresented = false }
        }
    }

    /// At the end of the tapped row: a spinner until the iPhone answers, then the check.
    @ViewBuilder
    private func progressMark(for drink: WatchDrinkType) -> some View {
        let isAdded = lastAdded == drink.id
        if isAdded || state.sending == .addDrink(typeId: drink.id) {
            Spacer()
            ZStack {
                if isAdded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Glance.success)
                        .transition(checkTransition)
                } else {
                    ProgressView()
                        .controlSize(.mini)
                        .transition(.opacity)
                }
            }
            .frame(width: 18, height: 18)
        }
    }

    private var checkTransition: AnyTransition {
        reduceMotion ? .opacity : .scale.combined(with: .opacity)
    }
}
