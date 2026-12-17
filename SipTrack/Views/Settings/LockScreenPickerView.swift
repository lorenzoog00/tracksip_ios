import SwiftUI
import UIKit

// MARK: - Lock Screen Picker

struct LockScreenPickerView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedIds: [String] = []

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 6) {
                    Text("Your Lock Screen and Dynamic Island show the same Quick Picks as the drink list: the night's latest drinks first, then your favorites, then the drinks you choose here.")
                        .font(.system(size: 16))
                        .foregroundStyle(AppColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                        .padding(.bottom, 8)

                    // Selected slots preview
                    HStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { slot in
                            let id = slot < selectedIds.count ? selectedIds[slot] : nil
                            let dt = id.flatMap { i in appState.allDrinkTypes.first { $0.id == i } }
                            SlotPreview(drinkType: dt, position: slot + 1)
                                .frame(maxWidth: .infinity)
                            if slot < 2 {
                                Rectangle()
                                    .fill(AppColors.border)
                                    .frame(width: 1, height: 60)
                            }
                        }
                    }
                    .padding(.vertical, 16)
                    .premiumCard(radius: 16)
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                    // All drinks list
                    ProfileSection(title: "All Drinks", icon: "wineglass.fill") {
                        ForEach(Array(appState.allDrinkTypes.enumerated()), id: \.element.id) { idx, dt in
                            if idx > 0 { ProfileDivider() }
                            Button {
                                if selectedIds.contains(dt.id) {
                                    selectedIds.removeAll { $0 == dt.id }
                                } else if selectedIds.count < 3 {
                                    selectedIds.append(dt.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(AppColors.accentDim)
                                            .frame(width: 34, height: 34)
                                        Image(systemName: dt.sfSymbol)
                                            .font(.system(size: 17))
                                            .foregroundStyle(AppColors.accent)
                                    }
                                    Text(dt.name)
                                        .font(.system(size: 17))
                                        .foregroundStyle(AppColors.text)
                                    Spacer()
                                    if selectedIds.contains(dt.id) {
                                        let pos = (selectedIds.firstIndex(of: dt.id) ?? 0) + 1
                                        Text("\(pos)")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.black)
                                            .frame(width: 24, height: 24)
                                            .background(AppColors.accent)
                                            .clipShape(Circle())
                                    } else if selectedIds.count >= 3 {
                                        Image(systemName: "circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(AppColors.border)
                                    } else {
                                        Image(systemName: "plus.circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(AppColors.textTertiary)
                                    }
                                }
                            }
                        }
                    }

                    Color.clear.frame(height: 24)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Lock Screen Drinks")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selectedIds = Array(appState.userProfile.liveActivityDrinkIds.prefix(3))
        }
        .onChange(of: selectedIds) { _, newValue in
            var profile = appState.userProfile
            profile.liveActivityDrinkIds = newValue
            appState.updateUserProfile(profile)
        }
    }
}

private struct SlotPreview: View {
    let drinkType: DrinkType?
    let position: Int

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(drinkType != nil ? AppColors.accent.opacity(0.15) : AppColors.border.opacity(0.3))
                    .frame(width: 44, height: 44)
                if let dt = drinkType {
                    Image(systemName: dt.sfSymbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(AppColors.accent)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 18))
                        .foregroundStyle(AppColors.textTertiary)
                }
            }
            if let dt = drinkType {
                Text(dt.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
            } else {
                Text("Empty")
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.textTertiary)
            }
            Text("\(position)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(drinkType != nil ? .black : AppColors.textTertiary)
                .frame(width: 15, height: 15)
                .background(drinkType != nil ? AppColors.accent : AppColors.border)
                .clipShape(Circle())
        }
    }
}

// MARK: - Supporting Views

private struct ProfileSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.accent)
                Text(title.uppercased())
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.textTertiary)
                    .kerning(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)

            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(16)
            .background(AppColors.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(AppColors.border, lineWidth: 1))
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Divider()
            .background(AppColors.border)
            .padding(.vertical, 2)
    }
}
