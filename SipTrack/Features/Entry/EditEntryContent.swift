import SwiftUI

/// The form for one logged drink: how many and when, its size, the volume, strength and
/// note it overrides, then save and delete.
struct EditEntryContent: View {
    struct Model {
        let drinkName: String
        let systemImage: String
        let sizes: [ServingSizeOption]
        let defaultVolumeMl: Double
        /// What the empty fields stand for: "355", "6.5".
        let volumePrompt: String
        let abvPrompt: String
        let timeRange: ClosedRange<Date>
        let canDelete: Bool
    }

    /// The fields as typed. An empty volume or strength keeps the drink's own.
    struct Draft: Equatable {
        var quantity: Int
        var volume: String
        var abv: String
        var comment: String
        var time: Date

        init(_ entry: DrinkEntry) {
            quantity = entry.quantity
            volume = entry.volumeOverrideMl.map { "\(Int($0))" } ?? ""
            abv = entry.abvOverride.map { String(format: "%.1f", $0) } ?? ""
            comment = entry.comment ?? ""
            time = entry.timestamp
        }

        var isValid: Bool {
            Self.valid(volume) { (1...2000).contains($0) } && Self.valid(abv) { $0 > 0 && $0 <= 100 }
        }

        /// The entry with the draft's changes. A new pour takes the name of the size it
        /// matches, if any.
        func applied(to entry: DrinkEntry, sizes: [ServingSizeOption]) -> DrinkEntry {
            var updated = entry
            updated.quantity = quantity
            if volume != Draft(entry).volume {
                updated.volumeOverrideMl = volume.isEmpty ? nil : Double(volume).map { min(max($0, 1), 2000) }
            }
            updated.abvOverride = abv.isEmpty ? nil : Double(abv).map { min(max($0, 0.1), 100) }
            updated.comment = comment.isEmpty ? nil : comment
            updated.timestamp = time
            if updated.volumeOverrideMl != entry.volumeOverrideMl {
                updated.servingSizeLabel = updated.volumeOverrideMl.flatMap { volume in
                    sizes.first { Int($0.volumeMl) == Int(volume) }?.label
                }
            }
            return updated
        }

        private static func valid(_ text: String, _ isAllowed: (Double) -> Bool) -> Bool {
            text.isEmpty || (Double(text).map(isAllowed) ?? false)
        }
    }

    struct Actions {
        var save: () -> Void = {}
        var delete: () -> Void = {}
    }

    let model: Model
    @Binding var draft: Draft
    var actions = Actions()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DSSpacing.s) {
                DSIconTile(systemName: model.systemImage, tint: DSColor.accent)
                Text(model.drinkName)
                    .dsText(.title, color: DSColor.textPrimary)
            }
            .padding(.horizontal, DSSpacing.xxs)

            DSSectionLabel(String(localized: "Drink"))
            DSListGroup {
                DSListRow(String(localized: "Quantity"), trailing: {
                    Stepper(value: $draft.quantity, in: 1...max(20, draft.quantity)) { DSListValue("\(draft.quantity)") }
                        .fixedSize()
                        .accessibilityLabel("Quantity")
                })
                DSListRow(String(localized: "Time"), trailing: {
                    DatePicker("Time", selection: $draft.time, in: model.timeRange,
                               displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                })
            }

            if !model.sizes.isEmpty {
                DSSectionLabel(String(localized: "Size"))
                DSListGroup {
                    ForEach(model.sizes) { size in
                        sizeRow(size)
                    }
                }
                .animation(reduceMotion ? DSMotion.fade : DSMotion.snap, value: draft.volume)
            }

            DSSectionLabel(String(localized: "Adjust"))
            DSListGroup {
                field(String(localized: "Volume (ml)"), prompt: model.volumePrompt, text: $draft.volume, keyboard: .decimalPad)
                field(String(localized: "ABV (%)"), prompt: model.abvPrompt, text: $draft.abv, keyboard: .decimalPad)
                field(String(localized: "Comment"), prompt: String(localized: "e.g. Strong pour"), text: $draft.comment, keyboard: .default)
            }

            VStack(spacing: DSSpacing.s) {
                Button("Save changes", action: actions.save)
                    .buttonStyle(.dsPrimary)
                    .disabled(!draft.isValid)
                if model.canDelete {
                    Button("Delete drink", role: .destructive, action: actions.delete)
                        .buttonStyle(.dsDestructive)
                }
            }
            .padding(.top, DSSpacing.l)
        }
        .dsScreenColumn(top: DSSpacing.m)
    }

    private func sizeRow(_ size: ServingSizeOption) -> some View {
        let isChosen = Int(size.volumeMl) == Int(Double(draft.volume) ?? model.defaultVolumeMl)
        return Button {
            draft.volume = size.volumeMl == model.defaultVolumeMl ? "" : "\(Int(size.volumeMl))"
        } label: {
            DSListRow(size.label, accessory: isChosen ? .symbol("checkmark") : .none,
                      trailing: { DSListValue("\(Int(size.volumeMl)) ml") })
        }
        .buttonStyle(.dsListRow)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func field(_ title: String, prompt: String, text: Binding<String>,
                       keyboard: UIKeyboardType) -> some View {
        DSListRow(title, trailing: {
            TextField(title, text: text, prompt: Text(prompt).foregroundStyle(DSColor.textTertiary))
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .dsText(.body, color: DSColor.textPrimary)
        })
    }
}

extension EditEntryContent.Model {
    /// Two IPAs, for the preview and the screenshot test.
    static let sample = Self(
        drinkName: "IPA", systemImage: "mug.fill",
        sizes: [ServingSizeOption(label: "Can", volumeMl: 355), ServingSizeOption(label: "Pint", volumeMl: 473)],
        defaultVolumeMl: 355, volumePrompt: "355", abvPrompt: "6.5",
        timeRange: Date.distantPast...Date.distantFuture, canDelete: true)
}
