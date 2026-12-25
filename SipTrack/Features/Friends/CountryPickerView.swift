import SwiftUI

/// Every country for the phone field: flag, name and dial code, searchable by
/// name ("mex", "México") or by dial code ("52", "+52").
struct CountryPickerView: View {
    /// The region currently chosen, marked with a check.
    let selected: String
    let onPick: (PhoneCountry) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.playHaptic) private var playHaptic
    @State private var query = ""

    private var results: [PhoneCountry] { PhoneNumbers.countries(matching: query) }

    var body: some View {
        NavigationStack {
            List(results) { country in
                Button {
                    playHaptic(.selection)
                    onPick(country)
                    dismiss()
                } label: {
                    HStack(spacing: DSSpacing.s) {
                        Text(country.flag)
                            .dsText(.title)
                        Text(country.name)
                            .foregroundStyle(DSColor.textPrimary)
                        Spacer()
                        Text(verbatim: "+\(country.dialCode)")
                            .foregroundStyle(DSColor.textSecondary)
                        if country.region == selected {
                            Image(systemName: "checkmark")
                                .dsText(.footnote, weight: .semibold)
                                .foregroundStyle(DSColor.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPlainButtonStyle())
                .listRowBackground(DSColor.surface)
                .accessibilityAddTraits(country.region == selected ? .isSelected : [])
            }
            .scrollContentBackground(.hidden)
            .background(DSColor.background)
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Country or code")
            .navigationTitle("Country")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
