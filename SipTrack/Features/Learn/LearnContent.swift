import SwiftUI

/// The Alcohol & BAC guide: the intoxication stages, then the topics, each opening in place
/// with its explanation and sources, then the reminder that it is not medical advice.
struct LearnContent: View {
    struct Model {
        struct Stage: Identifiable {
            var id: String { name }
            let name: String
            let range: String
            let blurb: String
            let color: Color
        }

        struct Topic: Identifiable {
            var id: String { title }
            let title: String
            let summary: String
            let systemImage: String
            var tint: Color? = nil
            let body: String
            let sources: [Source]
        }

        struct Source: Identifiable {
            var id: String { title }
            let title: String
            let url: URL
        }

        let stages: [Stage]
        let topics: [Topic]
    }

    let model: Model
    @State private var open: Set<String>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter open: The titles of the topics that start open.
    init(model: Model, open: Set<String> = []) {
        self.model = model
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text("Know what you're drinking")
                    .dsText(.title, color: DSColor.textPrimary)
                Text("What the science says about alcohol, BAC and your body.")
                    .dsText(.body, color: DSColor.textSecondary)
            }
            .padding(.horizontal, DSSpacing.xxs)

            DSSectionLabel(String(localized: "Intoxication stages"))
            DSListGroup {
                ForEach(model.stages) { stage in
                    DSListRow(stage.name, subtitle: Text(stage.blurb), size: .compact, subtitleLineLimit: nil,
                              leading: { Circle().fill(stage.color).frame(width: DSSize.dot, height: DSSize.dot) },
                              trailing: { DSListValue(stage.range) })
                }
            }

            DSSectionLabel(String(localized: "Topics"))
            DSListGroup {
                ForEach(model.topics) { topic in
                    topicRow(topic)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: DSSpacing.s) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .dsText(.body, color: DSColor.textTertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text("Not medical advice")
                        .dsText(.body, weight: .semibold, color: DSColor.textPrimary)
                    Text("Tracksip's BAC is an estimate from a model, and bodies vary. Never use it to decide whether you can drive. If in doubt, don't drive.")
                        .dsText(.footnote, color: DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            .padding(.top, DSSpacing.l)
        }
        .dsScreenColumn()
    }

    private func topicRow(_ topic: Model.Topic) -> some View {
        let isOpen = open.contains(topic.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? DSMotion.fade : DSMotion.travel) { open.formSymmetricDifference([topic.id]) }
            } label: {
                DSListRow(topic.title, subtitle: Text(topic.summary),
                          accessory: .symbol(isOpen ? "chevron.up" : "chevron.down"),
                          leading: { DSIconTile(systemName: topic.systemImage, tint: topic.tint) })
            }
            .buttonStyle(.dsListRow)
            .accessibilityValue(isOpen ? String(localized: "Open") : String(localized: "Closed"))

            if isOpen {
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    Text(topic.body)
                        .dsText(.body, color: DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    DSSectionLabel(String(localized: "Sources"))
                    ForEach(topic.sources) { source in
                        Link(destination: source.url) {
                            Label(source.title, systemImage: "arrow.up.right")
                                .dsText(.footnote, weight: .semibold, color: DSColor.textPrimary)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.m)
                .transition(.opacity)
            }
        }
    }
}

#Preview {
    ScrollView {
        LearnContent(model: .guide, open: [LearnContent.Model.guide.topics[0].id])
    }
    .background(DSColor.background)
    .preferredColorScheme(.dark)
}
