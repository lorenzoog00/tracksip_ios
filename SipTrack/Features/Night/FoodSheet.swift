import SwiftUI

/// "What did you eat?": a snack or a full meal, into the night.
struct FoodSheet: View {
    let onPick: (StomachState) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: DSSpacing.l) {
            Text("What did you eat?")
                .dsText(.headline, color: DSColor.textPrimary)
                .padding(.top, DSSpacing.l)
            HStack(spacing: DSSpacing.m) {
                ForEach([StomachState.snack, .fullMeal], id: \.self) { type in
                    Button { onPick(type) } label: {
                        VStack(spacing: DSSpacing.xs) {
                            Text(type.emoji)
                                .dsText(.display)
                            Text(type.displayName)
                                .dsText(.body, weight: .medium, color: DSColor.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, DSSpacing.l)
                        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                    }
                    .buttonStyle(DSPlainButtonStyle())
                }
            }
            .padding(.horizontal, DSSpacing.m)
            Button("Cancel", action: onCancel)
                .buttonStyle(.dsPill)
                .padding(.bottom, DSSpacing.l)
        }
        .frame(maxWidth: .infinity)
        .presentationDetents([.height(260)])
    }
}
