import SwiftUI
import UIKit

// MARK: - Lock Screen & haptics

struct LockScreenHapticsSettingsView: View {
    @EnvironmentObject var appState: AppState

    private var lockScreenNames: String {
        let names = appState.userProfile.liveActivityDrinkIds.compactMap { id in
            appState.allDrinkTypes.first { $0.id == id }?.name
        }
        return names.isEmpty ? "None selected" : names.joined(separator: ", ")
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    LockScreenPickerView()
                        .environmentObject(appState)
                        .endsAboveAppTabBar()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lock Screen drinks")
                            .foregroundStyle(AppColors.text)
                        Text(lockScreenNames)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.textSecondary)
                            .lineLimit(1)
                    }
                }
            } header: {
                Text("Lock Screen")
            }
            .settingsRows()

            Section {
                SettingsSwitch(
                    title: "Haptics",
                    subtitle: "Vibration feedback as you log drinks and track your night",
                    isOn: appState.settingBinding(\.hapticsEnabled)
                )
            } header: {
                Text("Feedback")
            }
            .settingsRows()
        }
        .settingsList()
        .navigationTitle("Lock Screen & haptics")
        .navigationBarTitleDisplayMode(.inline)
    }
}
