import Charts
import SwiftUI
import UIKit

/// The picture a night is shared as from its Summary: its name and length, the mean BAC, the
/// BAC hour by hour and the numbers, on a card the size of a phone's screen. It is drawn in
/// the app's own type and colours, at the default text size whatever the person's, since it
/// is a picture other people look at.
struct NightShareCard: View {
    let event: NightEvent
    let meanBAC: Double
    let drinkCount: Int
    let standardDrinks: Double
    let timeline: [BACDataPoint]
    /// nil while calories are turned off.
    let calories: Double?
    let waterCount: Int

    static let size = DSSize.shareCard

    private var stage: IntoxicationStage { IntoxicationStage.stage(for: meanBAC) }

    /// The card as an image, at three times its size.
    @MainActor
    func image() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.proposedSize = ProposedViewSize(Self.size)
        renderer.scale = 3
        return renderer.uiImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.l) {
            HStack {
                Text("TrackSip")
                    .dsText(.headline, color: DSColor.textSecondary)
                Spacer(minLength: DSSpacing.xs)
                Text(AppDates.formatter("MMM d, yyyy").string(from: event.startTime))
                    .dsText(.footnote, color: DSColor.textTertiary)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(event.displayName)
                    .dsText(.largeTitle, color: DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(FriendNightFormat.duration(event.duration)) night out")
                    .dsText(.body, color: DSColor.textSecondary)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("Mean BAC · \(stage.name)")
                    .dsText(.caption, color: DSColor.textSecondary)
                Text(BACFormat.percent(meanBAC))
                    .dsNumber(.display, color: stage.color)
            }

            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text("Hour by hour")
                    .dsText(.caption, color: DSColor.textSecondary)
                ShareCardChart(hours: ShareCardHours.make(timeline: timeline, start: event.startTime,
                                                          end: event.endTime))
            }

            DSStatGrid {
                DSStatCell(value: "\(drinkCount)", label: String(localized: "Drinks"))
                DSStatCell(value: NightFormat.decimal(standardDrinks), label: String(localized: "Standard drinks"))
                if let calories {
                    DSStatCell(value: "\(Int(calories))", label: String(localized: "Calories"))
                }
                DSStatCell(value: "\(waterCount)", label: String(localized: "Water"), tone: .water)
            }

            Spacer(minLength: 0)

            Text("Tracked with TrackSip")
                .dsText(.footnote, color: DSColor.textTertiary)
                .frame(maxWidth: .infinity)
        }
        .padding(DSSpacing.l)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                DSColor.background
                LinearGradient(colors: [stage.color.opacity(DSOpacity.stageWash), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.size.height / 2)
            }
        }
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
    }
}

/// One hour of the shared picture's chart: the BAC at its start.
nonisolated struct ShareCardHour: Identifiable, Equatable {
    let id: Int
    /// "9pm".
    let label: String
    let bac: Double
}

nonisolated enum ShareCardHours {
    /// A day at most, so no two hours share a label.
    static let most = 24

    /// The BAC at each hour from the start of the night to its end (the last reading while it
    /// goes on), read off the curve between its readings and never under zero.
    static func make(timeline: [BACDataPoint], start: Date, end: Date?) -> [ShareCardHour] {
        guard !timeline.isEmpty else { return [] }
        let sorted = timeline.sorted { $0.date < $1.date }
        let last = end ?? sorted.last?.date ?? start
        let hours = min(max(Int(ceil(last.timeIntervalSince(start) / 3600)), 1), most - 1)
        let format = AppDates.formatter("ha")
        return (0...hours).map { hour in
            let time = start.addingTimeInterval(Double(hour) * 3600)
            let bac = max(0, BACCalculator.interpolatedBAC(at: time, sorted: sorted))
            return ShareCardHour(id: hour, label: format.string(from: time).lowercased(), bac: bac)
        }
    }
}

/// The hours as bars in their stages' colours, as the bars of Stats are drawn.
private struct ShareCardChart: View {
    let hours: [ShareCardHour]

    var body: some View {
        Chart(hours) { hour in
            BarMark(x: .value("Hour", hour.label), y: .value("BAC", hour.bac))
                .foregroundStyle(IntoxicationStage.stage(for: hour.bac).color)
                .cornerRadius(DSRadius.inner / 2)
        }
        // Every other hour is named once there are more than fit.
        .statsChartAxes(showsCategory: { label in
            hours.count <= 8 || (hours.firstIndex { $0.label == label } ?? 0).isMultiple(of: 2)
        }) { $0.as(Double.self).map { BACFormat.text($0) } }
    }
}
