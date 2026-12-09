import SwiftUI

struct EditEntryView: View {
    let entry: DrinkEntry
    /// Shows a Delete button that closes the sheet and runs this.
    var onDelete: (() -> Void)? = nil
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var quantity: Int
    @State private var volumeStr: String
    @State private var abvStr: String
    @State private var comment: String
    @State private var time: Date

    private var drinkType: DrinkType? {
        appState.allDrinkTypes.first { $0.id == entry.drinkTypeId }
    }

    init(entry: DrinkEntry, onDelete: (() -> Void)? = nil) {
        self.entry = entry
        self.onDelete = onDelete
        _time       = State(initialValue: entry.timestamp)
        _quantity   = State(initialValue: entry.quantity)
        _volumeStr  = State(initialValue: entry.volumeOverrideMl.map { "\(Int($0))" } ?? "")
        _abvStr     = State(initialValue: entry.abvOverride.map { String(format: "%.1f", $0) } ?? "")
        _comment    = State(initialValue: entry.comment ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppColors.background.ignoresSafeArea()
                ScrollView {
                VStack(spacing: 20) {
                    // Drink name header
                    if let dt = drinkType {
                        HStack(spacing: 10) {
                            Image(systemName: dt.sfSymbol)
                                .font(.system(size: 22))
                                .foregroundStyle(AppColors.accent)
                            Text(dt.name)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(AppColors.text)
                        }
                        .padding(.top)
                    }

                    // Quantity stepper
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Quantity")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(AppColors.textSecondary)
                        HStack(spacing: 20) {
                            Button {
                                if quantity > 1 { quantity -= 1 }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundStyle(quantity > 1 ? AppColors.accent : AppColors.border)
                            }
                            Text("\(quantity)")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(AppColors.text)
                                .frame(minWidth: 40)
                            Button {
                                if quantity < 20 { quantity += 1 }
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundStyle(quantity < 20 ? AppColors.accent : AppColors.border)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding()
                    .background(AppColors.surface)
                    .cornerRadius(12)

                    if let dt = drinkType {
                        sizeChips(for: dt)
                    }

                    DatePicker("Time", selection: $time, in: timeRange,
                               displayedComponents: [.date, .hourAndMinute])
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AppColors.textSecondary)
                        .padding()
                        .background(AppColors.surface)
                        .cornerRadius(12)

                    // Overrides
                    VStack(spacing: 12) {
                        optionalField(
                            label: "Volume override (ml)",
                            placeholder: drinkType.map { "\(Int($0.defaultVolumeMl))" } ?? "355",
                            text: $volumeStr
                        )
                        optionalField(
                            label: "ABV override (%)",
                            placeholder: drinkType.map { String(format: "%.1f", $0.defaultAbv) } ?? "5.0",
                            text: $abvStr
                        )
                        optionalField(label: "Comment (optional)", placeholder: "e.g. Strong pour", text: $comment)
                    }

                    Button { save() } label: {
                        Text("Save Changes")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(canSave ? AppColors.accent : AppColors.border)
                            .foregroundStyle(canSave ? Color.black : AppColors.textTertiary)
                            .cornerRadius(14)
                    }
                    .disabled(!canSave)

                    if let onDelete {
                        Button(role: .destructive) {
                            dismiss()
                            onDelete()
                        } label: {
                            Label("Delete drink", systemImage: "trash")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(AppColors.danger)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                        }
                    }
                }
                .padding()
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(AppColors.textSecondary)
                }
            }
        }
    }

    /// From the night's start until now, widened to hold the time it already has.
    private var timeRange: ClosedRange<Date> {
        let start = appState.events.first { $0.id == entry.eventId }?.startTime ?? entry.timestamp
        return min(start, entry.timestamp)...max(Date(), entry.timestamp)
    }

    private func sizeChips(for drink: DrinkType) -> some View {
        let chosen = Double(volumeStr) ?? drink.defaultVolumeMl
        return HStack(spacing: 10) {
            ForEach(drink.servingSizeOptions) { size in
                let isChosen = Int(size.volumeMl) == Int(chosen)
                Button {
                    volumeStr = size.volumeMl == drink.defaultVolumeMl ? "" : "\(Int(size.volumeMl))"
                } label: {
                    VStack(spacing: 2) {
                        Text(size.label)
                            .font(.system(size: 16, weight: .semibold))
                        Text("\(Int(size.volumeMl)) ml")
                            .font(.system(size: 13))
                            .opacity(0.7)
                    }
                    .foregroundStyle(isChosen ? Color.black : AppColors.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(isChosen ? AppColors.accent : AppColors.surface,
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private func optionalField(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(AppColors.textSecondary)
            TextField(placeholder, text: text)
                .keyboardType(label.contains("Comment") ? .default : .decimalPad)
                .padding(12)
                .background(AppColors.surface)
                .cornerRadius(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.border, lineWidth: 1))
                .foregroundStyle(AppColors.text)
        }
    }

    private var volumeValid: Bool {
        guard !volumeStr.isEmpty else { return true }
        if let v = Double(volumeStr) { return v >= 1 && v <= 2000 }
        return false
    }

    private var abvValid: Bool {
        guard !abvStr.isEmpty else { return true }
        if let a = Double(abvStr) { return a > 0 && a <= 100 }
        return false
    }

    private var canSave: Bool { volumeValid && abvValid }

    private func save() {
        guard canSave else { return }
        var updated = entry
        updated.quantity         = quantity
        if volumeStr != (entry.volumeOverrideMl.map { "\(Int($0))" } ?? "") {
            updated.volumeOverrideMl = volumeStr.isEmpty ? nil : Double(volumeStr).map { min(max($0, 1), 2000) }
        }
        updated.abvOverride      = abvStr.isEmpty ? nil : Double(abvStr).map { min(max($0, 0.1), 100) }
        updated.comment          = comment.isEmpty ? nil : comment
        updated.timestamp        = time
        // A new pour takes the name of the size it matches, if any.
        if updated.volumeOverrideMl != entry.volumeOverrideMl {
            updated.servingSizeLabel = updated.volumeOverrideMl.flatMap { volume in
                drinkType?.servingSizeOptions.first { Int($0.volumeMl) == Int(volume) }?.label
            }
        }
        appState.updateEntry(updated)
        dismiss()
    }
}
