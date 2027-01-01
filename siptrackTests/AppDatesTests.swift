import Foundation
import Testing
@testable import siptrack

struct AppDatesTests {
    /// Noon so that no time zone can shift it onto another day or month.
    private let date = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 11, day: 16, hour: 12)
    )!

    private let englishWeekdays: Set<String> = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
        "Sunday"
    ]

    // The tests run with the app in English (the test plan's language), so `AppDates.locale`
    // is English here whatever the simulator's own locale is.

    @Test func monthNamesFollowTheAppsLanguageNotThePhones() {
        // The original bug: `DateFormatter` defaults to `Locale.current`, so on a
        // Spanish phone the calendar header said "noviembre" inside an English UI.
        #expect(AppDates.formatter("MMMM").string(from: date) == "November")
        #expect(AppDates.formatter("MMM").string(from: date) == "Nov")
        #expect(AppDates.formatter("MMMM yyyy").string(from: date) == "November 2026")
    }

    @Test func allTwelveMonthsAreEnglish() {
        let expected = [
            "January", "February", "March", "April", "May", "June", "July",
            "August", "September", "October", "November", "December"
        ]
        #expect(AppDates.formatter("MMMM").monthSymbols == expected)
    }

    @Test func weekdayNamesFollowTheAppsLanguageToo() {
        // A screen reading "lunes, November 16" is worse than either language
        // on its own, so the weekday patterns go through the same locale.
        let weekday = AppDates.formatter("EEEE").string(from: date)
        #expect(englishWeekdays.contains(weekday), "weekday was “\(weekday)”")
    }

    @Test func theSwiftUIFormatStyleUsesTheSameLocale() {
        // `Text(date, format: .dateTime.month(...))` is a separate mechanism
        // from `DateFormatter` and localises independently, so it needs its own
        // check or half the screens drift back.
        #expect(date.formatted(.dateTime.month(.wide).locale(AppDates.locale)) == "November")
        #expect(date.formatted(.dateTime.month(.abbreviated).locale(AppDates.locale)) == "Nov")
    }

    @Test func aDateStyleFormatterFollowsTheAppsLanguage() {
        let text = AppDates.formatter(dateStyle: .medium).string(from: date)
        #expect(text.contains("Nov"), "medium date was “\(text)”")
    }

    @Test func timesAreLeftOnTheDevicesOwnClockPreference() {
        // Deliberate: forcing en_US here would push a phone set to a 24-hour
        // clock back to "9:30 PM". Only the names follow the app's language.
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        #expect(formatter.locale.identifier != AppDates.locale.identifier)
    }

    @Test func inSpanishAPatternIsReorderedForTheLanguage() {
        // Another language takes the fields of the pattern, in its own order and words.
        let spanish = Locale(identifier: "es_MX")
        let day = AppDates.formatter("EEEE, MMM d", locale: spanish).string(from: date).lowercased()
        #expect(day.contains("lunes") && day.contains("16") && day.contains("nov"), "was “\(day)”")
        #expect(day.hasPrefix("lunes"), "was “\(day)”")
        let month = AppDates.formatter("MMMM yyyy", locale: spanish).string(from: date).lowercased()
        #expect(month.contains("noviembre") && month.contains("2026"), "was “\(month)”")
    }

    @Test func inEnglishThePatternIsKeptAsWritten() {
        // English keeps the exact pattern, "16 Nov 2026" and not the template's "Nov 16, 2026".
        #expect(AppDates.formatter("d MMM yyyy").string(from: date) == "16 Nov 2026")
    }
}
