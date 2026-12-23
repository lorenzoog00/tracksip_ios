import Foundation

/// Month and weekday names in the app's own language: `DateFormatter` and `Date.FormatStyle`
/// default to `Locale.current`, which can differ from the language the app is shown in. Times are
/// left on the device locale, so a phone set to 24-hour clock keeps showing 21:30.
enum AppDates {
    /// English: `en_US_POSIX`, fixed, so iOS cannot restyle it. Another language the app is shown
    /// in: that language with the phone's region ("es" on a phone in Mexico: `es_MX`).
    static let locale = Bundle.main.preferredLocalizations.first.flatMap { $0.hasPrefix("en") ? nil : $0 }
        .map { Locale(components: .init(languageCode: .init($0), languageRegion: Locale.current.region)) }
        ?? Locale(identifier: "en_US_POSIX")

    /// A formatter for a fixed pattern, in the app's language: in English the pattern as
    /// written, in another language the same fields in that language's order ("lunes 3 nov").
    static func formatter(_ dateFormat: String, locale: Locale = locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        if locale.identifier == "en_US_POSIX" {
            formatter.dateFormat = dateFormat
        } else {
            formatter.setLocalizedDateFormatFromTemplate(dateFormat)
        }
        return formatter
    }

    /// A formatter for one of the system date styles, in the app's language.
    static func formatter(
        dateStyle: DateFormatter.Style, timeStyle: DateFormatter.Style = .none
    ) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter
    }
}

extension Date.FormatStyle {
    /// Months and weekdays in the app's language, for `Text(date, format:)` call sites.
    var inAppLanguage: Date.FormatStyle { locale(AppDates.locale) }
}
