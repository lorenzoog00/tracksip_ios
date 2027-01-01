import SwiftUI

extension View {
    /// The bar of a sheet that can be left without doing what it is for: its title in the
    /// middle and Cancel before it. Inside the sheet's `NavigationStack`.
    func dsSheetHeader(_ title: LocalizedStringKey, onCancel: @escaping () -> Void) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
    }
}
