import SwiftUI

/// One line of a night card's summary: "4 drinks", "0.082 peak BAC".
nonisolated struct NightCardStat: Identifiable, Equatable {
    var value: String
    var label: String
    /// The alcohol level the value is, if it is one: it is written in its stage's colour.
    var level: Double?

    var id: String { label }
}

/// What a night's card shows.
nonisolated enum NightCardFace: Equatable {
    /// The night's drinks as one number: a night with no photo, in Photos.
    case drinks(Int)
    /// A short summary, in Stats.
    case stats([NightCardStat])
    /// The night's photos, one at a time: how many there are and which one is on show.
    case photos(count: Int, showing: Int)

    var accessibilityHint: String {
        switch self {
        case .photos: String(localized: "Plays the night's photos")
        case .drinks, .stats: String(localized: "Opens the night")
        }
    }
}

/// One past night in the Nights carousel: a flat card with the date, the name and one of
/// three faces, the drinks one coloured by the night's own alcohol curve. It is a label; the
/// screen wraps it in the link that opens the night.
/// `photo` is drawn edge to edge under the text of the photos face, and not at all on the
/// other two.
struct NightCard<Photo: View>: View {
    private let date: String
    private let name: String
    private let face: NightCardFace
    private let size: CGSize
    private let curve: BACPath?
    private let photo: Photo

    init(date: String, name: String, face: NightCardFace, size: CGSize, curve: BACPath? = nil,
         @ViewBuilder photo: () -> Photo) {
        self.curve = curve
        self.date = date
        self.name = name
        self.face = face
        self.size = size
        self.photo = photo()
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
    }

    var body: some View {
        Group {
            switch face {
            case .drinks(let count):
                drinksFace(count)
            case .stats(let stats):
                statsFace(stats)
            case .photos(let count, let showing):
                photosFace(count: count, showing: showing)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(DSColor.surface)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityHint(face.accessibilityHint)
    }

    private var dateLine: some View {
        Text(date)
            .dsText(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// Two lines where the face has the room, so a long name reads further.
    private func nameLine(lines: Int, reservesSpace: Bool = false) -> some View {
        Text(name)
            .dsText(.body, weight: .semibold)
            .lineLimit(lines, reservesSpace: reservesSpace)
            .multilineTextAlignment(.leading)
    }

    /// The hill takes the height the text leaves. The name keeps the room of two lines even
    /// when it has one, so every night's hill is as tall and they compare at a glance.
    private func drinksFace(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                dateLine
                    .foregroundStyle(DSColor.textSecondary)
                Text("\(count)")
                    .dsText(.display)
                    .monospacedDigit()
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .accessibilityLabel(count == 1 ? "1 drink" : "\(count) drinks")
                nameLine(lines: 2, reservesSpace: true)
                    .foregroundStyle(DSColor.textPrimary)
            }
            .padding(.horizontal, DSSpacing.s)
            .layoutPriority(1)
            Spacer(minLength: DSSpacing.xs)
            NightHill(curve: curve)
                .frame(maxWidth: .infinity, maxHeight: size.height * 0.33)
        }
        .padding(.top, DSSpacing.s)
        .padding(.bottom, DSSpacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func statsFace(_ stats: [NightCardStat]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            dateLine
                .foregroundStyle(DSColor.textSecondary)
            nameLine(lines: 1)
                .foregroundStyle(DSColor.textPrimary)
            Spacer(minLength: DSSpacing.xxs)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                ForEach(stats) { stat in
                    HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xxs) {
                        Text(stat.value)
                            .dsText(.body, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(stat.level.map { IntoxicationStage.stage(for: $0).colorOnDark } ?? DSColor.textPrimary)
                        Text(stat.label)
                            .dsText(.footnote, color: DSColor.textSecondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
        }
        .padding(DSSpacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func photosFace(count: Int, showing: Int) -> some View {
        ZStack {
            photo
            // Dark at both ends, so the white text reads over any photo.
            LinearGradient(
                stops: [.init(color: DSColor.background.opacity(0.55), location: 0),
                        .init(color: .clear, location: 0.3),
                        .init(color: .clear, location: 0.55),
                        .init(color: DSColor.background.opacity(0.75), location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                dateLine
                Spacer(minLength: 0)
                nameLine(lines: 2)
                Label(count == 1 ? "1 photo" : "\(count) photos", systemImage: "photo.on.rectangle")
                    .dsText(.footnote)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Which photo is on, as stories show it; past a dozen they'd be too thin.
                if count > 1 && count <= 12 {
                    HStack(spacing: DSSize.progressLine) {
                        ForEach(0..<count, id: \.self) { index in
                            Capsule()
                                .fill(index <= showing ? DSColor.textPrimary : DSColor.textTertiary)
                                .frame(height: DSSize.progressLine)
                        }
                    }
                    .animation(.easeInOut(duration: 0.3), value: showing)
                    .accessibilityHidden(true)
                }
            }
            .foregroundStyle(DSColor.textPrimary)
            .padding(DSSpacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

extension NightCard where Photo == EmptyView {
    /// A card with no photo to draw: the drinks and the stats faces.
    init(date: String, name: String, face: NightCardFace, size: CGSize, curve: BACPath? = nil) {
        self.init(date: date, name: name, face: face, size: size, curve: curve) {
            EmptyView()
        }
    }
}
