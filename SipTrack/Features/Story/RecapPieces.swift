import SwiftUI
import UIKit

/// A photo of the recap filling the screen, darkened at the top for the heading and at the
/// bottom for the strip. The recap draws its controls over it, the video draws it alone.
struct RecapBackdrop: View {
    let image: UIImage

    var body: some View {
        GeometryReader { geometry in
            NightPhotoFrame(image: image, size: geometry.size)
        }
        .overlay { RecapScrim() }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Darkens the top of a photo for the header and its bottom for the strip.
struct RecapScrim: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: DSColor.background.opacity(0.45), location: 0),
            .init(color: .clear, location: 0.18),
            .init(color: .clear, location: 0.55),
            .init(color: DSColor.background.opacity(0.85), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// The night's name and date, small, over the photos: "Friday Night", "Fri, Dec 20".
struct RecapHeading: View {
    let title: String
    let date: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .dsText(.headline, color: DSColor.textPrimary)
            Text(date)
                .dsText(.footnote, color: DSColor.textSecondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The night's numbers, on the recap's last page and in its video.
struct RecapStats: View {
    let stats: [MorningRecapContent.Model.Stat]

    var body: some View {
        DSStatGrid {
            ForEach(stats.indices, id: \.self) { i in
                let stat = stats[i]
                DSStatCell(value: stat.value, label: stat.label, detail: stat.detail, tone: stat.tone)
            }
        }
    }
}

/// The one line of numbers under a photo: the level, the drink and the time.
struct RecapPhotoStrip: View {
    let photo: MorningRecapContent.Model.Photo

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if let label = photo.label {
                Text(LocalizedStringKey(label.rawValue))
                    .dsText(.caption, color: DSColor.textPrimary)
            }
            Rectangle()
                .fill(DSColor.separator)
                .frame(height: DSSize.hairline)
            HStack(alignment: .top, spacing: DSSpacing.s) {
                column(Text(photo.bacText) + Text("%").font(.footnote), tint: DSColor.accent) {
                    HStack(spacing: DSSpacing.xxs) {
                        Circle()
                            .fill(IntoxicationStage.stage(for: photo.bac).color)
                            .frame(width: DSSize.dot, height: DSSize.dot)
                        Text(photo.stage)
                    }
                }
                divider
                column(Text("\(photo.drinkNumber)"), tint: DSColor.textPrimary) { Text(photo.drinkName) }
                divider
                column(Text(photo.time), tint: DSColor.textPrimary) { Text(photo.period) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MorningRecapContent.spoken(photo))
    }

    private func column(_ value: Text, tint: Color, @ViewBuilder detail: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            value
                .dsNumber(.largeTitle, weight: .light, color: tint)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            detail()
                .dsText(.footnote, color: DSColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var divider: some View {
        Rectangle()
            .fill(DSColor.separator)
            .frame(width: DSSize.hairline)
    }
}
