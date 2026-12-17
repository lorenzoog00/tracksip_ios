import SwiftUI
import UIKit

/// Where a row of the Summary leads. `SummaryView` pushes it.
enum SummaryDestination: Hashable {
    case story
    case morningPlan
    case analysis
    case enableAIReports
    case log
}

/// What the Summary asks for when it is touched. `SummaryView` answers; a picture of the
/// screen answers with nothing.
struct SummaryActions {
    /// Opens the full chart, at a moment if one was touched.
    var openChart: (SummarySnapshot.Moment?) -> Void
    var open: (SummaryDestination) -> Void
    /// Opens the story at one of its photos, zooming from the thumbnail.
    var openPhoto: (StoryAsset, UIImage?, Namespace.ID) -> Void
    var checkIn: () -> Void
    var playVideo: () -> Void
    var delete: () -> Void

    static var inert: SummaryActions {
        SummaryActions(openChart: { _ in }, open: { _ in }, openPhoto: { _, _, _ in },
                       checkIn: {}, playVideo: {}, delete: {})
    }
}

/// Everything a past night's Summary draws, from values, most looked at first: the title;
/// the peak and its curve in one card that opens the full chart; the numbers; the morning
/// plan; the story with its photos; the key moments; how the night compares; then the log
/// and the calories behind rows of their own; the notes and Delete.
struct SummaryContent: View {
    private let snapshot: SummarySnapshot
    @Binding private var notes: String
    private let notesSaved: Bool
    private let actions: SummaryActions
    @State private var showsBurns: Bool
    @Namespace private var photoTransition
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter showsBurns: Whether the calories' activities start open. They start
    ///   closed on the screen; a picture opens them to show them.
    init(snapshot: SummarySnapshot, notes: Binding<String>, notesSaved: Bool, actions: SummaryActions,
         showsBurns: Bool = false) {
        self.snapshot = snapshot
        _notes = notes
        self.notesSaved = notesSaved
        self.actions = actions
        _showsBurns = State(initialValue: showsBurns)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBlock
            hero
            DSStatGrid {
                ForEach(snapshot.stats) { stat in
                    DSStatCell(value: stat.value, label: stat.label, tone: stat.isWater ? .water : .neutral)
                }
            }
            .padding(.top, snapshot.peak == nil && snapshot.curve == nil ? DSSpacing.m : DSSpacing.s)
            if snapshot.morning != .hidden {
                DSListGroup { morningRow }
                    .padding(.top, DSSpacing.l)
            }
            if let story = snapshot.story {
                DSListGroup { storyRows(story) }
                    .padding(.top, snapshot.morning == .hidden ? DSSpacing.l : DSSpacing.s)
            }
            moments
            comparison
            details
            notesSection
            Button("Delete night", role: .destructive, action: actions.delete)
                .buttonStyle(.dsDestructive)
                .padding(.top, DSSpacing.xl)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.bottom, DSSpacing.xl)
    }

    // MARK: Top

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(snapshot.title)
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(snapshot.dateLine)
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.xxs)
        .padding(.top, DSSpacing.xs)
    }

    /// The peak over its curve, in one card. With a curve, the whole card opens the full
    /// chart.
    @ViewBuilder
    private var hero: some View {
        if snapshot.peak != nil || snapshot.curve != nil {
            Group {
                if let curve = snapshot.curve {
                    Button { actions.openChart(nil) } label: {
                        heroCard
                            .contentShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
                    }
                    .buttonStyle(DSPlainButtonStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(heroAccessibilityLabel(curve))
                    .accessibilityHint("Opens the full chart")
                    .accessibilityAddTraits(.isButton)
                } else {
                    heroCard
                }
            }
            .padding(.top, DSSpacing.m)
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if let peak = snapshot.peak {
                DSStatHero(label: "Peak", value: peak.value, detail: Text(peak.detail))
            }
            if let curve = snapshot.curve {
                VStack(spacing: DSSpacing.xxs) {
                    DSSparkline(values: curve.values, marks: curve.drinks, from: curve.start, to: curve.end)
                    curveFooter(curve)
                }
            }
        }
        .padding(DSSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    /// When the night started and ended, under the curve, with what touching it does.
    private func curveFooter(_ curve: SummarySnapshot.Curve) -> some View {
        HStack(spacing: DSSpacing.xs) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.start))
                    .foregroundStyle(DSColor.textTertiary)
            }
            Spacer(minLength: 0)
            Label("Full chart", systemImage: "arrow.up.left.and.arrow.down.right")
                .foregroundStyle(DSColor.textSecondary)
            Spacer(minLength: 0)
            if !dynamicTypeSize.isAccessibilitySize {
                Text(NightReview.time(curve.end))
                    .foregroundStyle(DSColor.textTertiary)
            }
        }
        .dsText(.footnote)
        .lineLimit(1)
    }

    private func heroAccessibilityLabel(_ curve: SummarySnapshot.Curve) -> String {
        let span = "Alcohol curve, \(NightReview.time(curve.start)) to \(NightReview.time(curve.end))"
        guard let peak = snapshot.peak else { return span }
        return "Peak \(peak.value), \(peak.detail). \(span)"
    }

    // MARK: The morning and the story

    @ViewBuilder
    private var morningRow: some View {
        let tile = DSIconTile(systemName: "sunrise")
        switch snapshot.morning {
        case .hidden:
            EmptyView()
        case .oldReport:
            Button { actions.open(.analysis) } label: {
                DSListRow("Night analysis", accessory: .chevron,
                          leading: { DSIconTile(systemName: "sparkles") })
            }
            .buttonStyle(.dsListRow)
        case .enableAI:
            Button { actions.open(.enableAIReports) } label: {
                DSListRow("Morning plan", subtitle: Text(MorningPlanDisplay.enableAILine),
                          subtitleLineLimit: nil, accessory: .chevron, leading: { tile })
            }
            .buttonStyle(.dsListRow)
        case .tomorrow:
            DSListRow("Morning plan", subtitle: Text("Ready tomorrow morning"), leading: { tile })
                .accessibilityElement(children: .combine)
        case .checkIn:
            DSListRow("Morning plan", subtitle: Text("Tell us how you feel to get yours."),
                      subtitleLineLimit: nil,
                      leading: { tile },
                      trailing: {
                          Button("Check in", action: actions.checkIn)
                              .buttonStyle(.dsPill(.primary))
                      })
        case .building:
            DSListRow("Morning plan", subtitle: Text("Building your plan…"),
                      leading: { tile }, trailing: { ProgressView() })
                .accessibilityElement(children: .combine)
        case .plan(let headline, let isRecovery):
            Button { actions.open(.morningPlan) } label: {
                DSListRow("Morning plan", subtitle: Self.planLine(headline: headline, isRecovery: isRecovery),
                          subtitleLineLimit: 2, accessory: .chevron, leading: { tile })
            }
            .buttonStyle(.dsListRow)
        }
    }

    /// The plan's headline; a heavy morning says so first, in red.
    private static func planLine(headline: String, isRecovery: Bool) -> Text {
        guard isRecovery else { return Text(headline) }
        return Text("Recovery mode · ").foregroundStyle(DSColor.danger) + Text(headline)
    }

    /// The story's row with a thumbnail of the start, the middle and the end of the night,
    /// each with its time, and the saved video's row if there is one.
    @ViewBuilder
    private func storyRows(_ story: SummarySnapshot.Story) -> some View {
        VStack(spacing: 0) {
            Button { actions.open(.story) } label: {
                DSListRow(Self.storyTitle(story), subtitle: Self.storySubtitle(story).map { Text($0) },
                          subtitleLineLimit: nil, accessory: .chevron,
                          leading: { DSIconTile(systemName: "play.fill") })
            }
            .buttonStyle(.dsListRow)
            if !story.previews.isEmpty {
                HStack(spacing: DSSpacing.xxs) {
                    ForEach(0..<3, id: \.self) { slot in
                        if slot < story.previews.count {
                            let asset = story.previews[slot]
                            SummaryStoryThumbnail(asset: asset, image: story.thumbnails[asset.id],
                                                  namespace: photoTransition) { image in
                                actions.openPhoto(asset, image, photoTransition)
                            }
                        } else {
                            Color.clear
                                .aspectRatio(SummaryStoryThumbnail.aspectRatio, contentMode: .fit)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.bottom, DSSpacing.m)
            }
        }
        if story.hasSavedVideo {
            Button(action: actions.playVideo) {
                DSListRow("Play saved video", subtitle: Text("On this device"),
                          leading: { DSIconTile(systemName: "play.rectangle") })
            }
            .buttonStyle(.dsListRow)
        }
    }

    /// "Story · 6 photos"; "moments" once a clip is among them.
    static func storyTitle(_ story: SummarySnapshot.Story) -> String {
        let total = story.photoCount + story.clipCount
        guard total > 0 else { return "Story" }
        if story.clipCount == 0 { return "Story · \(total) \(total == 1 ? "photo" : "photos")" }
        return "Story · \(total) \(total == 1 ? "moment" : "moments")"
    }

    static func storySubtitle(_ story: SummarySnapshot.Story) -> String? {
        if story.photoCount + story.clipCount == 0 { return "Replay the night with your photos and clips." }
        return story.created ? nil : "Ready to make"
    }

    // MARK: Sections

    @ViewBuilder
    private var moments: some View {
        if !snapshot.moments.isEmpty {
            DSSectionLabel("Key moments")
            DSListGroup {
                ForEach(snapshot.moments) { moment in
                    Button { actions.openChart(moment) } label: {
                        DSListRow(moment.title, subtitle: Text(moment.detail), subtitleLineLimit: nil,
                                  accessory: .symbol("chart.xyaxis.line"),
                                  leading: { DSIconTile(systemName: moment.icon) })
                    }
                    .buttonStyle(.dsListRow)
                    .accessibilityHint("Shows this on the chart")
                }
            }
        }
    }

    /// The night's pace and water beside the person's usual, as numbers like the ones above.
    @ViewBuilder
    private var comparison: some View {
        if let comparison = snapshot.comparison {
            DSSectionLabel("Compared with your last \(comparison.count) nights")
            DSStatGrid {
                DSStatCell(value: Self.decimal(comparison.pace), label: "Standard drinks per hour",
                           detail: "Usual \(Self.decimal(comparison.usualPace))")
                DSStatCell(value: Self.decimal(comparison.water), label: "Glasses of water per drink",
                           detail: "Usual \(Self.decimal(comparison.usualWater))", tone: .water)
            }
            footnote("Pace uses the full logged duration. Your usual is the median. One glass is 250 mL.")
        }
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// What is looked at least, each behind a row: the log on a page of its own, and the
    /// activities that would burn the night's calories, which open in place.
    @ViewBuilder
    private var details: some View {
        let burnCalories = snapshot.burns.isEmpty ? nil : snapshot.calories
        if !snapshot.log.isEmpty || burnCalories != nil {
            DSSectionLabel("Details")
            DSListGroup {
                if !snapshot.log.isEmpty {
                    Button { actions.open(.log) } label: {
                        DSListRow("Log", subtitle: Text("Drinks, water and food"), accessory: .chevron,
                                  leading: { DSIconTile(systemName: "list.bullet") },
                                  trailing: { DSListValue("\(snapshot.log.count)") })
                    }
                    .buttonStyle(.dsListRow)
                }
                if let burnCalories {
                    burnsToggle(calories: burnCalories)
                    if showsBurns {
                        ForEach(snapshot.burns) { burn in
                            DSListRow(burn.name, size: .compact,
                                      leading: { DSIconTile(systemName: burn.icon) },
                                      trailing: { DSListValue(burn.duration) })
                                .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            if burnCalories != nil && showsBurns {
                footnote("Estimates use fixed activity rates. Actual energy use varies.")
            }
        }
    }

    private func burnsToggle(calories: Int) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { showsBurns.toggle() }
        } label: {
            DSListRow("To burn \(calories) kcal", subtitle: Text("Running, cycling, swimming, walking"),
                      subtitleLineLimit: nil,
                      accessory: .symbol(showsBurns ? "chevron.up" : "chevron.down"),
                      leading: { DSIconTile(systemName: "flame") })
        }
        .buttonStyle(.dsListRow)
        .accessibilityValue(showsBurns ? "Shown" : "Hidden")
        .accessibilityHint(showsBurns ? "Hides the activities" : "Shows how long each activity takes")
    }

    @ViewBuilder
    private var notesSection: some View {
        DSSectionLabel("Notes")
        // The note's own text, hidden, gives the field its height, so a long note or a large
        // text size grows the field instead of cutting it; a spare line keeps the last whole.
        Text(notes + "\n")
            .dsText(.body)
            .padding(.horizontal, DSSpacing.xxs)
            .padding(.vertical, DSSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: DSSize.textArea - 2 * DSSpacing.xs, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $notes)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textPrimary)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .accessibilityLabel("Notes")
            }
            .padding(DSSpacing.xs)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        if notesSaved {
            Label("Saved", systemImage: "checkmark")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textSecondary)
                .padding(.horizontal, DSSpacing.xxs)
                .padding(.top, DSSpacing.xs)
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
}

/// A photo or clip of the night, with the time it was taken, which opens the story at it.
struct SummaryStoryThumbnail: View {
    static let aspectRatio: CGFloat = 3.0 / 4.0

    private let asset: StoryAsset
    private let namespace: Namespace.ID
    private let open: (UIImage?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?

    /// - Parameter image: The thumbnail, if it is already in hand; otherwise it loads.
    init(asset: StoryAsset, image: UIImage? = nil, namespace: Namespace.ID, open: @escaping (UIImage?) -> Void) {
        self.asset = asset
        self.namespace = namespace
        self.open = open
        _image = State(initialValue: image)
    }

    var body: some View {
        Button { open(image) } label: {
            Color.clear
                .aspectRatio(Self.aspectRatio, contentMode: .fit)
                .background(DSColor.surfaceRaised)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .overlay(alignment: .bottom) { badges }
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.inner, style: .continuous))
                .contentShape(Rectangle())
                .matchedTransitionSource(id: asset.id, in: namespace)
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel("Open \(asset.isVideo ? "clip" : "photo") at \(NightReview.time(asset.timestamp))")
        .task(id: asset.id) {
            for await thumbnail in NightPhotoStore.thumbnail(for: asset.id, size: CGSize(width: 420, height: 740)) {
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion || image != nil ? nil : .easeOut(duration: 0.20)) {
                    image = thumbnail
                }
            }
        }
    }

    /// The time on the bottom left and, on a clip, a play mark on the right. They keep one
    /// size at every text size, since the button's label already says both.
    private var badges: some View {
        HStack(spacing: DSSpacing.xxs) {
            Text(NightReview.time(asset.timestamp))
                .monospacedDigit()
                .padding(.horizontal, DSSpacing.xs)
                .padding(.vertical, DSSpacing.xxs)
                .background(DSColor.background.opacity(DSOpacity.pressed), in: Capsule())
            Spacer(minLength: 0)
            if asset.isVideo {
                Image(systemName: "play.fill")
                    .padding(DSSpacing.xxs)
                    .background(DSColor.background.opacity(DSOpacity.pressed), in: Circle())
            }
        }
        .dsText(.caption)
        .dynamicTypeSize(.large)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(DSColor.textPrimary)
        .padding(DSSpacing.xxs)
        .accessibilityHidden(true)
    }
}

/// Every drink, water and snack of the night, in order, opened from the Summary's Log row.
struct SummaryLogScreen: View {
    let rows: [SummarySnapshot.LogRow]

    var body: some View {
        ScrollView {
            DSListGroup {
                ForEach(rows) { row in
                    DSListRow(row.label, size: .compact, trailing: { DSListValue(NightReview.time(row.time)) })
                        .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
        }
        .background(DSColor.background)
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// An old night's report or recovery brief, as it has always looked, on a page of its own.
struct SummaryAnalysisScreen: View {
    let eventId: String

    var body: some View {
        ScrollView {
            NightAnalysisCard(eventId: eventId)
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.s)
        }
        .background(DSColor.background)
        .navigationTitle("Night analysis")
        .navigationBarTitleDisplayMode(.inline)
    }
}
