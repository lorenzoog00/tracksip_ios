import SwiftUI

/// The night's full chart, which can be touched and turned, over the night in progress or its
/// Summary: at a moment if one was chosen, with the moment it relates to.
struct NightChartSheet: View {
    let data: NightBACChartData
    @State private var selection: Date?
    @State private var relatedTime: Date?
    @Environment(\.dismiss) private var dismiss

    init(data: NightBACChartData, at time: Date? = nil, relatedTime: Date? = nil) {
        self.data = data
        _selection = State(initialValue: time)
        _relatedTime = State(initialValue: relatedTime)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                NightBACChartCard(
                    data: data,
                    externalSelection: Binding(
                        get: { selection },
                        set: {
                            selection = $0
                            relatedTime = nil
                        }
                    ),
                    relatedTime: relatedTime,
                    showsTitle: false
                )
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
            }
            .background(DSColor.background)
            .navigationTitle("BAC timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
            }
        }
    }
}
