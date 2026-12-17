import SwiftUI

extension View {
    /// The Summary's bar: the system's back on the left, share on the right, and no title,
    /// since the night's name is the page's own title under the bar. Share is one tap, or a
    /// menu that also offers the PDF when the night has a report.
    func summaryToolbar(canExportReport: Bool, onShareCard: @escaping () -> Void,
                        onExportReport: @escaping () -> Void) -> some View {
        modifier(SummaryToolbar(canExportReport: canExportReport, onShareCard: onShareCard,
                                onExportReport: onExportReport))
    }
}

private struct SummaryToolbar: ViewModifier {
    let canExportReport: Bool
    let onShareCard: () -> Void
    let onExportReport: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    shareButton
                }
            }
    }

    @ViewBuilder
    private var shareButton: some View {
        if canExportReport {
            Menu {
                Button(action: onShareCard) {
                    Label("Share Night Card", systemImage: "square.and.arrow.up")
                }
                Button(action: onExportReport) {
                    Label("Export Health Report (PDF)", systemImage: "doc.text.fill")
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            Button(action: onShareCard) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}
