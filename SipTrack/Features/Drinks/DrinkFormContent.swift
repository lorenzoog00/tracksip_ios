import SwiftUI

/// Where the lookup that fills the form in stands.
enum DrinkLookupStatus: Equatable {
    case idle, loading
    case failed(String)
}

/// "New Drink" and "Edit Drink": for a new one, a lookup that fills the form in from a
/// name; then the drink's name and time to finish, its serving, its icon and its colour,
/// and Save. The values live in the host, which saves them.
struct DrinkFormContent: View {
    @Binding var values: DrinkFormValues
    @Binding var query: String
    let lookup: DrinkLookupStatus
    /// What the lookup last said, shown under it.
    let note: String?
    let isNew: Bool
    let showsCalories: Bool
    /// Arrived from Getting Started to set calories: that field is outlined and scrolled to.
    let highlightsCalories: Bool
    let onAutofill: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playHaptic) private var playHaptic

    static let calorieFieldID = "calories-per-serving"

    private var canAutofill: Bool {
        lookup != .loading && (try? DrinkLookup.normalizedQuery(query)) != nil
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if isNew {
                        DSSectionLabel(String(localized: "Fill in for me"))
                        autofill
                    }
                    DSSectionLabel(String(localized: "Drink"))
                    DSListGroup {
                        DrinkFieldRow(label: String(localized: "Name"), placeholder: String(localized: "e.g. Rosé Wine"), text: $values.name)
                        DrinkFieldRow(label: String(localized: "Time to finish"), placeholder: "20", unit: "min",
                                      text: $values.minutes, keyboard: .numberPad)
                    }
                    footnote(String(localized: "How long you typically take to drink one. Used to spread your BAC rise realistically."))
                    DSSectionLabel(String(localized: "Serving"))
                    DSListGroup {
                        DrinkFieldRow(label: String(localized: "Volume"), placeholder: "355", unit: "ml", text: $values.volume,
                                      keyboard: .decimalPad)
                        DrinkFieldRow(label: String(localized: "ABV"), placeholder: "5.0", unit: "%", text: $values.abv,
                                      keyboard: .decimalPad)
                        // Hidden, the drink keeps the calories it has.
                        if showsCalories {
                            DrinkFieldRow(label: String(localized: "Calories"), placeholder: "150", unit: "cal",
                                          text: $values.calories, keyboard: .decimalPad)
                        }
                    }
                    .guideHighlight(highlightsCalories && showsCalories, radius: DSRadius.card)
                    .id(Self.calorieFieldID)
                    if highlightsCalories && showsCalories {
                        footnote(String(localized: "Enter the calories for the serving size above, then save."))
                    }
                    DSSectionLabel(String(localized: "Icon"))
                    icons
                    colorLabel
                    swatches
                    Button(isNew ? "Add drink" : "Save changes", action: onSave)
                        .buttonStyle(.dsPrimary)
                        .disabled(!values.isValid)
                        .padding(.top, DSSpacing.l)
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.xl)
                // The sections make room as the examples go and the lookup's line changes.
                .animation(roomChange, value: query.isEmpty)
                .animation(roomChange, value: lookup)
                .animation(roomChange, value: note)
            }
            .task {
                guard highlightsCalories else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                scroll.scrollTo(Self.calorieFieldID, anchor: .center)
            }
        }
        .background(DSColor.background)
        .navigationTitle(isNew ? "New Drink" : "Edit Drink")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
    }

    private var roomChange: Animation { reduceMotion ? DSMotion.fade : DSMotion.settle }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .dsText(.footnote)
            .foregroundStyle(DSColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DSSpacing.xxs)
            .padding(.top, DSSpacing.xs)
    }

    // MARK: - Lookup

    private var autofill: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            HStack(spacing: DSSpacing.xs) {
                // Taken from the suggestions so the placeholder is covered by the same test: a
                // preset's name here would teach the user that the field only repeats what
                // they could have tapped.
                TextField("e.g. \(DrinkLookup.examples.first ?? "")", text: $query)
                    .dsText(.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(onAutofill)
                    .foregroundStyle(DSColor.textPrimary)
                    .padding(.horizontal, DSSpacing.s)
                    .frame(minHeight: DSSize.touchTarget)
                    .background(DSColor.surfaceRaised, in: Self.tile)
                Button(action: onAutofill) {
                    // A stack, so the two glyphs fade over one tile.
                    ZStack {
                        if lookup == .loading {
                            ProgressView().tint(DSColor.onPrimary)
                        } else {
                            Image(systemName: "sparkles")
                                .dsText(.body, weight: .semibold)
                                .dynamicTypeSize(.large)
                        }
                    }
                    .foregroundStyle(canAutofill ? DSColor.onPrimary : DSColor.textTertiary)
                    .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                    .background(canAutofill || lookup == .loading ? DSColor.primaryFill : DSColor.surfaceRaised,
                                in: Self.tile)
                }
                .buttonStyle(DSPlainButtonStyle())
                .disabled(!canAutofill)
                .accessibilityLabel("Fill in the drink's details")
            }
            // Only while the field is empty: once there is something to look up, the
            // suggestions are in the way of the button.
            if query.isEmpty && lookup != .loading {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.xs) {
                        ForEach(DrinkLookup.examples, id: \.self) { example in
                            Button(example) {
                                query = example
                            }
                            .buttonStyle(.dsPill)
                        }
                    }
                }
            }
            lookupLine
        }
        .dsCard()
    }

    private var lookupLine: some View {
        Group {
            if case .failed(let message) = lookup {
                Text(message)
                    .foregroundStyle(DSColor.danger)
            } else if let note {
                Text(note)
                    .foregroundStyle(DSColor.textSecondary)
            } else {
                Text("Name any drink — even one that isn't in the list. We'll estimate the \(showsCalories ? String(localized: "pour, ABV and calories") : String(localized: "pour and ABV")) for you to check. Looked up with AI. Only the name you type is sent.")
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .dsText(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Icon and colour

    private var icons: some View {
        choiceGrid(DrinkFormValues.iconNames, id: \.symbol) { icon in
            let symbol = icon.symbol
            let isOn = values.icon == symbol
            choice(icon.name, isOn: isOn, action: { pick(symbol, for: \.icon) }) {
                Image(systemName: symbol)
                    .dsText(.title, weight: .regular)
                    .dynamicTypeSize(.large)
                    .foregroundStyle(isOn ? DSColor.onPrimary : DSColor.textSecondary)
                    .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                    .background(isOn ? DSColor.primaryFill : DSColor.surfaceRaised, in: Self.tile)
            }
        }
    }

    @ViewBuilder
    private var colorLabel: some View {
        if values.colorHex != nil {
            DSSectionLabel(String(localized: "Color"), actionTitle: String(localized: "Clear")) {
                pick(nil, for: \.colorHex)
            }
        } else {
            DSSectionLabel(String(localized: "Color"))
        }
    }

    private var swatches: some View {
        choiceGrid(DrinkFormValues.swatches, id: \.hex) { swatch in
            let isOn = values.colorHex == swatch.hex
            choice(swatch.name, isOn: isOn, action: { pick(isOn ? nil : swatch.hex, for: \.colorHex) }) {
                Circle()
                    .fill(DrinkType.color(hex: swatch.hex) ?? DSColor.surfaceRaised)
                    .frame(width: DSSize.swatch, height: DSSize.swatch)
                    .overlay {
                        if isOn {
                            Circle().strokeBorder(DSColor.textPrimary, lineWidth: DSSize.hairline * 2)
                            Image(systemName: "checkmark")
                                .dsText(.footnote, weight: .bold)
                                .dynamicTypeSize(.large)
                                .foregroundStyle(DSColor.textPrimary)
                        }
                    }
                    .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
            }
        }
    }

    /// A card of touch-sized choices that wrap to the width.
    private func choiceGrid<Item, ID: Hashable, Cell: View>(
        _ items: [Item], id: KeyPath<Item, ID>, @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: DSSize.touchTarget), spacing: DSSpacing.xs)],
                  spacing: DSSpacing.xs) {
            ForEach(items, id: id, content: cell)
        }
        .dsCard()
    }

    /// An icon or a colour chosen: its mark fades across, with a tick.
    private func pick<Value: Equatable>(_ value: Value, for field: WritableKeyPath<DrinkFormValues, Value>) {
        guard values[keyPath: field] != value else { return }
        playHaptic(.selection)
        withAnimation(DSMotion.fade) { values[keyPath: field] = value }
    }

    /// One choice of a grid, named for VoiceOver and marked when it is the one picked.
    private func choice<Content: View>(_ name: String, isOn: Bool, action: @escaping () -> Void,
                                       @ViewBuilder label: () -> Content) -> some View {
        Button(action: action, label: label)
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityLabel(name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private static let tile = RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous)
}

/// A field of the drink form: its name on the left, what is typed on the right, and its
/// unit after it. At the largest text sizes the name sits above.
struct DrinkFieldRow: View {
    let label: String
    let placeholder: String
    var unit: String?
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.s))
        layout {
            Text(label)
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DSSpacing.xxs) {
                TextField(placeholder, text: $text)
                    .dsText(.body)
                    .keyboardType(keyboard)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .foregroundStyle(DSColor.textPrimary)
                    .accessibilityLabel(label)
                if let unit {
                    Text(unit)
                        .dsText(.body)
                        .foregroundStyle(DSColor.textSecondary)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
        .frame(minHeight: DSSize.row)
    }
}
