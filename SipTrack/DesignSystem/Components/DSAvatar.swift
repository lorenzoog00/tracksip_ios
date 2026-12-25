import SwiftUI

/// A person's avatar colour, read from the "#RRGGBB" their profile stores. It is the
/// person's own data, not a colour of the design, so it is the one colour that is not a token.
nonisolated struct DSAvatarFill: Equatable, Sendable {
    /// Each from 0 to 1, in sRGB.
    let red: Double
    let green: Double
    let blue: Double

    /// Nil for anything that is not six hexadecimal digits, with or without the "#": a
    /// profile with no colour stores an empty string.
    init?(hex: String) {
        var digits = Substring(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        if digits.hasPrefix("#") {
            digits = digits.dropFirst()
        }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
            return nil
        }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// How light the colour is, from 0 (black) to 1 (white): the relative luminance that
    /// contrast ratios are worked out from.
    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Whether the initial reads better dark than white on this colour: whichever of the
    /// two has the higher contrast ratio with it.
    var takesDarkInitial: Bool {
        let withDark = (luminance + 0.05) / 0.05
        let withWhite = 1.05 / (luminance + 0.05)
        return withDark >= withWhite
    }

    /// The letter an avatar with no photo shows: the first letter or digit of the name, in
    /// capitals, past any "@". Empty when the name has none.
    static func initial(of name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return String(first).uppercased()
    }
}

/// A person's photo in a circle, or their initial on their own colour when they have none.
/// VoiceOver skips it: the name it stands for is always beside it.
struct DSAvatar: View {
    nonisolated enum Size {
        /// As small as an icon: in the tab bar, or two overlapping in a row.
        case small
        /// In a row.
        case regular
        /// On a card about one person.
        case large
        /// At the top of someone's profile.
        case profile

        var side: CGFloat {
            switch self {
            case .small: DSSize.avatarSmall
            case .regular: DSSize.avatar
            case .large: DSSize.avatarLarge
            case .profile: DSSize.avatarProfile
            }
        }

        var initialStyle: DSTextStyle {
            switch self {
            case .small: .caption
            case .regular: .body
            case .large: .title
            case .profile: .display
            }
        }
    }

    private let name: String
    private let fill: DSAvatarFill?
    private let photoURL: URL?
    private let size: Size
    @Environment(\.avatarPhotos) private var photos
    @Environment(\.displayScale) private var displayScale
    /// The photo on show, and the URL it came from. Held here, so memory running short never
    /// takes a face off the screen.
    @State private var loaded: (url: URL, image: UIImage)?

    /// - Parameters:
    ///   - name: The display name, or the username when there is none.
    ///   - colorHex: The profile's avatar colour, as stored.
    init(name: String, colorHex: String, photoURL: URL? = nil, size: Size = .regular) {
        self.name = name
        self.fill = DSAvatarFill(hex: colorHex)
        self.photoURL = photoURL
        self.size = size
    }

    var body: some View {
        initial
            .overlay {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .transition(.opacity)
                }
            }
            .frame(width: size.side, height: size.side)
            .clipShape(Circle())
            .accessibilityHidden(true)
            .task(id: photoURL) { await load() }
    }

    /// As loaded here, else from memory: a face already seen, in a row scrolled back to, never
    /// shows its letter first.
    private var photo: UIImage? {
        guard let photoURL else { return nil }
        if let loaded, loaded.url == photoURL { return loaded.image }
        return photos.cached(photoURL, pixels)
    }

    /// What the photo is decoded to fill: the circle at the screen's scale.
    private var pixels: CGSize {
        CGSize(width: size.side * displayScale, height: size.side * displayScale)
    }

    /// Fades the photo in over the initial, unless memory has it. One that can't be had leaves
    /// the initial.
    private func load() async {
        guard let photoURL, loaded?.url != photoURL else { return }
        if let image = photos.cached(photoURL, pixels) {
            loaded = (url: photoURL, image: image)
        } else if let image = await photos.load(photoURL, pixels), !Task.isCancelled {
            withAnimation(DSMotion.fade) { loaded = (url: photoURL, image: image) }
        }
    }

    /// Under the photo while it loads, and in its place when there is none.
    private var initial: some View {
        Text(DSAvatarFill.initial(of: name))
            .dsText(size.initialStyle, weight: .bold)
            // The circle does not grow with the text size, so neither does its letter.
            .dynamicTypeSize(.large)
            .foregroundStyle(initialColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fillColor)
    }

    private var fillColor: Color {
        guard let fill else { return DSColor.surfaceRaised }
        return Color(.sRGB, red: fill.red, green: fill.green, blue: fill.blue, opacity: 1)
    }

    private var initialColor: Color {
        guard let fill else { return DSColor.textPrimary }
        return fill.takesDarkInitial ? DSColor.onPrimary : DSColor.textPrimary
    }
}
