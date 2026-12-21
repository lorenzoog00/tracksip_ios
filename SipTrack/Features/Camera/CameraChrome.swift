import SwiftUI

// What the night camera, its preview and its covers share: the bar, the 3:4 column, the
// stamp, and the plain glyph buttons over the black.

/// A camera screen's column: the bar, the photo in the biggest 3:4 frame that fits, then the
/// stamp and the controls. A toast that comes up over it ("Posted" for the last shot, or one
/// turned down) sits above the stamp and the controls, never on them; the claim goes as the
/// screen does.
struct CameraColumn<Bar: View, Photo: View, Stamp: View, Controls: View>: View {
    @ViewBuilder let bar: Bar
    @ViewBuilder let photo: (CGSize) -> Photo
    @ViewBuilder let stamp: Stamp
    @ViewBuilder let controls: Controls

    @State private var controlsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            bar
            GeometryReader { geometry in
                photo(Self.photoSize(fitting: geometry.size))
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
            VStack(spacing: DSSpacing.s) {
                stamp
                controls
                    .frame(maxWidth: .infinity, minHeight: DSSize.shutter)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.top, DSSpacing.m)
            .padding(.bottom, DSSpacing.s)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                controlsHeight = height
            }
        }
        .raisesToasts(by: controlsHeight, releaseAtOnce: true)
    }

    /// The biggest 3:4 portrait frame that fits.
    static func photoSize(fitting space: CGSize) -> CGSize {
        let width = max(0, min(space.width, space.height * 3 / 4))
        return CGSize(width: width, height: width * 4 / 3)
    }
}

/// The bar over a camera screen: a button at each end, and between them whom the photo is
/// for, when it says.
struct CameraTopBar<Leading: View, Trailing: View>: View {
    var title: String?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            leading
            Spacer()
            trailing
        }
        .overlay {
            if let title {
                Text(title)
                    .dsText(.headline, color: DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, DSSize.touchTarget + DSSpacing.xs)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.horizontal, DSSpacing.xs)
        .frame(height: DSSize.cameraBar)
    }
}

extension CameraTopBar where Trailing == EmptyView {
    init(title: String? = nil, @ViewBuilder leading: () -> Leading) {
        self.init(title: title, leading: leading, trailing: { EmptyView() })
    }
}

/// An icon on the camera's black, without a fill: close, discard, flash. It keeps one size,
/// like a navigation bar's.
struct CameraGlyphButton: View {
    let systemName: String
    let label: String
    var tint = DSColor.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .dsText(.title, weight: .semibold, color: tint)
                .dynamicTypeSize(.large)
                .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
        .accessibilityLabel(label)
    }
}

/// "🍸 Margarita · drink 3 · 0.061%" on a dark chip, the BAC in its stage colour, as the post
/// will show it: clamped to the server's limits, like the queued post. Under it `footnote`:
/// why the photo stays on the phone, or for how long friends see it.
struct PhotoStampLine: View {
    let stamp: PhotoStamp
    let footnote: String?
    /// VoiceOver reads the chip; the preview says it on the photo instead.
    var speaks = true

    var body: some View {
        let stamp = stamp.clampedToServerLimits()
        VStack(spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.xs) {
                if let glyph = stamp.glyph {
                    Text(glyph)
                        .dsText(.body)
                }
                PhotoStampLabel(stamp: stamp)
            }
            .padding(.horizontal, DSSpacing.s)
            .padding(.vertical, DSSpacing.xs)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stamp.spokenText)
            .accessibilityHidden(!speaks)
            if let footnote {
                Text(footnote)
                    .dsText(.footnote, color: DSColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

/// A stamp's words, its BAC in the stage colour. When the line doesn't fit, the BAC moves to
/// a line of its own and only the drink name is cut: the BAC is never shrunk or cut.
struct PhotoStampLabel: View {
    let stamp: PhotoStamp

    var body: some View {
        let parts = stamp.parts
        ViewThatFits(in: .horizontal) {
            Text(Self.text(stamp))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: DSSpacing.xxs / 2) {
                HStack(spacing: 0) {
                    Text(parts.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(parts.count)
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(DSColor.textPrimary)
                if let bac = stamp.bac, let bacText = parts.bac {
                    Text(bacText)
                        .foregroundStyle(IntoxicationStage.stage(for: bac).color)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .dsText(.body, weight: .medium)
        .monospacedDigit()
    }

    /// The stamp's text in white, its BAC part in the stage colour.
    static func text(_ stamp: PhotoStamp) -> AttributedString {
        let full = stamp.text
        var plain = AttributedString(full)
        plain.foregroundColor = DSColor.textPrimary
        guard let bac = stamp.bac else { return plain }
        let value = BACFormat.percent(bac)
        guard full.hasSuffix(value) else { return plain }
        var result = AttributedString(String(full.dropLast(value.count)))
        result.foregroundColor = DSColor.textPrimary
        var bacPart = AttributedString(value)
        bacPart.foregroundColor = IntoxicationStage.stage(for: bac).color
        result += bacPart
        return result
    }
}
