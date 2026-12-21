import SwiftUI

/// The camera cover once its night is gone: black, with Close, and it closes itself once
/// the cover has finished coming up. Closing it from `onAppear`, mid-presentation, was
/// ignored and stranded a black screen with no way out.
struct NightGoneCover: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close camera")
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
        .statusBarHidden(true)
        .task {
            // Past the cover's own presentation, which drops a dismiss made during it.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}
