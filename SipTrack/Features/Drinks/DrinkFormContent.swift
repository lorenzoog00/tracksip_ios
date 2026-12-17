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

    static let calorieFieldID = "calories-per-serving"

    private var canAutofill: Bool {
        lookup != .loading && (try? DrinkLookup.normalizedQuery(query)) != nil
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if isNew {
                        DSSectionLabel("Fill in for me")
                        autofill
                    }
                    DSSectionLabel("Drink")
                    DSListGroup {
                        DrinkFieldRow(label: "Name", placeholder: "e.g. Rosé Wine", text: $values.name)
                        DrinkFieldRow(label: "Time to finish", placeholder: "20", unit: "min",
                                      text: $values.minutes, keyboard: .numberPad)
                    }
                    footnote("How long you typically take to drink one. Used to spread your BAC rise realistically.")
                    DSSectionLabel("Serving")
                    DSListGroup {
                        DrinkFieldRow(label: "Volume", placeholder: "355", unit: "ml", text: $values.volume,
                                      keyboard: .decimalPad)
                        DrinkFieldRow(label: "ABV", placeholder: "5.0", unit: "%", text: $values.abv,
                                      keyboard: .decimalPad)
                        // Hidden, the drink keeps the calories it has.
                        if showsCalories {
                            DrinkFieldRow(label: "Calories", placeholder: "150", unit: "cal",
                                          text: $values.calories, keyboard: .decimalPad)
                        }
                    }
                    .guideHighlight(highlightsCalories && showsCalories, radius: DSRadius.card)
                    .id(Self.calorieFieldID)
                    if highlightsCalories && showsCalories {
                        footnote("Enter the calories for the serving size above, then save.")
                    }
                    DSSectionLabel("Icon")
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
                    .background(DSColor.surfaceRaised,
                                in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
                Button(action: onAutofill) {
                    Group {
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
                                in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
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
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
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
                Text("Name any drink — even one that isn't in the list. We'll estimate the \(showsCalories ? "pour, ABV and calories" : "pour and ABV") for you to check. Looked up with AI. Only the name you type is sent.")
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .dsText(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Icon and colour

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: DSSize.touchTarget), spacing: DSSpacing.xs)]
    }

    private var icons: some View {
        LazyVGrid(columns: gridColumns, spacing: DSSpacing.xs) {
            ForEach(DrinkFormValues.icons, id: \.self) { symbol in
                let isOn = values.icon == symbol
                Button {
                    values.icon = symbol
                } label: {
                    Image(systemName: symbol)
                        .dsText(.title, weight: .regular)
                        .dynamicTypeSize(.large)
                        .foregroundStyle(isOn ? DSColor.onPrimary : DSColor.textSecondary)
                        .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                        .background(isOn ? DSColor.primaryFill : DSColor.surfaceRaised,
                                    in: RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
                }
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityLabel(symbol)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    @ViewBuilder
    private var colorLabel: some View {
        if values.colorHex != nil {
            DSSectionLabel("Color", actionTitle: "Clear") {
                values.colorHex = nil
            }
        } else {
            DSSectionLabel("Color")
        }
    }

    private var swatches: some View {
        LazyVGrid(columns: gridColumns, spacing: DSSpacing.xs) {
            ForEach(DrinkFormValues.swatches, id: \.hex) { swatch in
                let isOn = values.colorHex == swatch.hex
                Button {
                    values.colorHex = isOn ? nil : swatch.hex
                } label: {
                    Circle()
                        .fill(Self.color(swatch.hex))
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
                .buttonStyle(DSPlainButtonStyle())
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(DSSpacing.m)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// A drink's stored colour. It is the drink's own data, like an avatar's, not a colour
    /// of the design.
    private static func color(_ hex: String) -> Color {
        guard let fill = DSAvatarFill(hex: hex) else { return DSColor.surfaceRaised }
        return Color(.sRGB, red: fill.red, green: fill.green, blue: fill.blue)
    }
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

    init(label: String, placeholder: String, unit: String? = nil, text: Binding<String>,
         keyboard: UIKeyboardType = .default) {
        self.label = label
        self.placeholder = placeholder
        self.unit = unit
        _text = text
        self.keyboard = keyboard
    }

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
