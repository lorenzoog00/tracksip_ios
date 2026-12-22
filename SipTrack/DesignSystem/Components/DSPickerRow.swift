import SwiftUI

/// A choice of a few under its title, with a line under it when the choice needs saying.
struct DSPickerRow<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let segments: [(value: Value, title: String)]
    private let note: String?

    init(_ title: String, selection: Binding<Value>, segments: [(value: Value, title: String)],
         note: String? = nil) {
        self.title = title
        _selection = selection
        self.segments = segments
        self.note = note
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(title)
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textPrimary)
            DSSegmentedControl(selection: $selection, segments: segments)
            if let note {
                Text(note)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.s)
    }
}
