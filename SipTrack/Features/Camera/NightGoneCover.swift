import SwiftUI

/// The camera cover once its night is gone: black, with Close, and it closes itself once
/// the cover has finished coming up. Closing it from `onAppear`, mid-presentation, was
/// ignored and stranded a black screen with no way out.
struct NightGoneCover: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CameraTopBar {
            CameraGlyphButton(systemName: "xmark", label: String(localized: "Close camera")) { dismiss() }
        } trailing: { EmptyView() }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DSColor.background.ignoresSafeArea())
        .statusBarHidden(true)
        .task {
            await CameraPause.wait(CameraPause.presentation)
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}
