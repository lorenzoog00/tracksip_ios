import SwiftUI

/// The app's colours, named for what they mean. The app is dark only, so each is one value.
///
/// Amber (`accent`) is for the alcohol level, for something new the person has not seen
/// yet, for the one main action of a screen (`brand`) and for the ring round its one number
/// (`DSRing`), and nothing else: not decoration.
/// "Live" is `success`. The colours of the alcohol stages are information, in `Stage`, and
/// reach screens through `IntoxicationStage`. What is coloured only to be told apart is cool
/// (`Section`): the warm colours always say a level.
nonisolated enum DSColor {
    // The ones the Lock Screen, the Dynamic Island and the Watch share are set in `Glance`.
    static let background = Glance.background
    /// Groups, cards and controls that sit on the background.
    static let surface = Glance.surface
    /// What sits on a surface: a neutral pill, an icon tile, the selected segment.
    static let surfaceRaised = Color(rgb: 0x2C2C2E)
    static let separator = Color(rgb: 0xFFFFFF, opacity: 0.08)
    /// Darkens a photo under text or a spinner drawn on it.
    static let scrim = Color(rgb: 0x000000, opacity: 0.6)
    /// Darkens the blurred fill behind a photo shown whole.
    static let photoBackdrop = Color(rgb: 0x000000, opacity: 0.35)

    static let textPrimary = Glance.textPrimary
    static let textSecondary = Glance.textSecondary
    static let textTertiary = Color(rgb: 0xEBEBF5, opacity: 0.32)

    static let accent = Glance.accent
    static let success = Glance.success
    static let danger = Glance.danger
    static let water = Glance.water
    /// Food on the night screen, beside water's blue and End's red: the night's quick
    /// actions are told apart by colour.
    static let food = accent

    /// A selected chip, check or row is white, with its content in the background colour.
    static let primaryFill = textPrimary
    static let onPrimary = background
    /// The brand's amber on a screen's main action (`.dsPrimary`, `.dsPill(.primary)`), with
    /// its label in black: Start Night, Post, Accept.
    static let brand = accent
    static let onBrand = background

    /// The parts of the app Nights leads to, each told apart by its colour.
    nonisolated enum Section {
        static let stats = Color(rgb: 0x4C94FF)
        static let coach = Color(rgb: 0x9D7BFF)
        static let goals = Color(rgb: 0xE58BFF)
        static let drinks = Color(rgb: 0x52CDF2)
    }

    /// A drink's colour when it has none of its own, by its icon (`DrinkType.color`).
    nonisolated enum Drink {
        static let beer = Color(rgb: 0xF0A830)
        static let redWine = Color(rgb: 0xC0392B)
        static let whiteWine = Color(rgb: 0xECF0F1)
        static let sparkling = Color(rgb: 0xF1C40F)
    }

    /// The turtle on the bar of the drink under way: its skin and the lines of its shell,
    /// which is `success`.
    nonisolated enum Turtle {
        static let skin = Color(rgb: 0x7BED9F)
        static let shellLines = Color(rgb: 0x14804A)
    }

    /// The seven alcohol stages, Sober to Danger, for `IntoxicationStage`. A stage's colour
    /// paints its BAC, its word and the camera on a live night. Sober is a light leaf green,
    /// lighter and more yellow than live's `success` so the two stay apart on the night that
    /// starts Sober; Danger is the one dark enough for white on it.
    nonisolated enum Stage {
        /// The same seven as 0xRRGGBB, for what leaves the app as text (`hex`): the Live
        /// Activity's colour and the BAC history the lock screen syncs.
        nonisolated enum RGB {
            static let sober: UInt32 = 0x92E35F
            static let buzzed: UInt32 = 0xFFD60A
            static let tipsy: UInt32 = 0xFFA502
            static let impaired: UInt32 = 0xFF6348
            static let drunk: UInt32 = 0xFF4757
            static let veryDrunk: UInt32 = 0xE0245E
            static let danger: UInt32 = 0xB71540
        }

        static let sober = Color(rgb: RGB.sober)
        static let buzzed = Color(rgb: RGB.buzzed)
        static let tipsy = Color(rgb: RGB.tipsy)
        static let impaired = Color(rgb: RGB.impaired)
        static let drunk = Color(rgb: RGB.drunk)
        static let veryDrunk = Color(rgb: RGB.veryDrunk)
        static let danger = Color(rgb: RGB.danger)
        /// Danger as text or a line on black or on a card, where its own red is too dark to read.
        static let dangerOnDark = Color(rgb: 0xFF2D6F)

        /// "#92E35F".
        static func hex(_ value: UInt32) -> String {
            String(format: "#%06X", value & 0xFFFFFF)
        }

        /// Text and icons on the six lighter stages.
        static let onLight = Color(rgb: 0x000000, opacity: 0.82)
        /// Text and icons on Danger.
        static let onDanger = DSColor.textPrimary
    }
}
