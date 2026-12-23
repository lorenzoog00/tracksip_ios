import Foundation

// Statutory general-driver drink-drive BAC limit (BAC %) by ISO-3166 alpha-2
// country code. Where a country has multiple sub-jurisdictions (UK Scotland
// 0.05 vs Eng/Wales/NI 0.08, US Utah 0.05 vs other states 0.08) we list the
// most common / federal value and note it.
//
// Sources: WHO BAC limits indicator, Wikipedia "Drunk driving law by country"
// (cross-checked May 2026), IARD, drinkdriving.org. See
// .planning/research/BAC-ACCURACY-RESEARCH.md §11.
struct LegalBACLimit: Identifiable, Equatable {
    let countryCode: String   // ISO-3166 alpha-2, uppercased
    let name: String
    let general: Double
    let novice: Double
    let commercial: Double
    let note: String?

    var id: String { countryCode }

    var flagEmoji: String {
        countryCode.unicodeScalars.compactMap { s -> String? in
            guard s.value >= 65, s.value <= 90 else { return nil }
            return UnicodeScalar(127397 + s.value).map { String($0) }
        }.joined()
    }

    func limit(for driver: DriverType) -> Double {
        switch driver {
        case .general:    return general
        case .novice:     return novice
        case .commercial: return commercial
        }
    }
}

enum LegalBACLimits {
    /// The limits a person can pick by hand when no country is set, or for one night.
    static let manualChoices: [Double] = [0.00, 0.02, 0.03, 0.05, 0.08]

    // ~55 jurisdictions covering >90% of the SipTrack user base. Ordered
    // alphabetically by display name for the picker.
    static let all: [LegalBACLimit] = [
        .init(countryCode: "AR", name: String(localized: "Argentina"),       general: 0.05, novice: 0.02, commercial: 0.00, note: nil),
        .init(countryCode: "AU", name: String(localized: "Australia"),       general: 0.05, novice: 0.00, commercial: 0.00, note: String(localized: "Zero for L/P plates & heavy vehicles")),
        .init(countryCode: "AT", name: String(localized: "Austria"),         general: 0.05, novice: 0.01, commercial: 0.01, note: nil),
        .init(countryCode: "BE", name: String(localized: "Belgium"),         general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "BR", name: String(localized: "Brazil"),          general: 0.02, novice: 0.00, commercial: 0.00, note: String(localized: "Effectively zero (lab tolerance only)")),
        .init(countryCode: "CA", name: String(localized: "Canada"),          general: 0.08, novice: 0.00, commercial: 0.04, note: String(localized: "Federal criminal 0.08; provincial admin 0.05")),
        .init(countryCode: "CL", name: String(localized: "Chile"),           general: 0.03, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "CN", name: String(localized: "China"),           general: 0.02, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "CO", name: String(localized: "Colombia"),        general: 0.04, novice: 0.04, commercial: 0.00, note: nil),
        .init(countryCode: "CZ", name: String(localized: "Czech Republic"),  general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "DK", name: String(localized: "Denmark"),         general: 0.05, novice: 0.02, commercial: 0.05, note: String(localized: "Novice 0.02 from July 2025")),
        .init(countryCode: "EG", name: String(localized: "Egypt"),           general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "EE", name: String(localized: "Estonia"),         general: 0.02, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "FI", name: String(localized: "Finland"),         general: 0.05, novice: 0.05, commercial: 0.00, note: nil),
        .init(countryCode: "FR", name: String(localized: "France"),          general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "DE", name: String(localized: "Germany"),         general: 0.05, novice: 0.00, commercial: 0.00, note: String(localized: "Zero for under-21 & first 2 years")),
        .init(countryCode: "GR", name: String(localized: "Greece"),          general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "HU", name: String(localized: "Hungary"),         general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "IS", name: String(localized: "Iceland"),         general: 0.05, novice: 0.05, commercial: 0.00, note: nil),
        .init(countryCode: "IN", name: String(localized: "India"),           general: 0.03, novice: 0.03, commercial: 0.00, note: nil),
        .init(countryCode: "ID", name: String(localized: "Indonesia"),       general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "IE", name: String(localized: "Ireland"),         general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "IL", name: String(localized: "Israel"),          general: 0.024, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "IT", name: String(localized: "Italy"),           general: 0.05, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "JP", name: String(localized: "Japan"),           general: 0.03, novice: 0.03, commercial: 0.03, note: nil),
        .init(countryCode: "KE", name: String(localized: "Kenya"),           general: 0.08, novice: 0.08, commercial: 0.08, note: nil),
        .init(countryCode: "KR", name: String(localized: "South Korea"),     general: 0.03, novice: 0.03, commercial: 0.03, note: nil),
        .init(countryCode: "MX", name: String(localized: "Mexico"),          general: 0.08, novice: 0.08, commercial: 0.04, note: nil),
        .init(countryCode: "MY", name: String(localized: "Malaysia"),        general: 0.08, novice: 0.08, commercial: 0.08, note: nil),
        .init(countryCode: "NL", name: String(localized: "Netherlands"),     general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "NZ", name: String(localized: "New Zealand"),     general: 0.05, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "NG", name: String(localized: "Nigeria"),         general: 0.05, novice: 0.05, commercial: 0.05, note: nil),
        .init(countryCode: "NO", name: String(localized: "Norway"),          general: 0.02, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "PE", name: String(localized: "Peru"),            general: 0.05, novice: 0.05, commercial: 0.00, note: nil),
        .init(countryCode: "PH", name: String(localized: "Philippines"),     general: 0.05, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "PL", name: String(localized: "Poland"),          general: 0.02, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "PT", name: String(localized: "Portugal"),        general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "RO", name: String(localized: "Romania"),         general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "RU", name: String(localized: "Russia"),          general: 0.016, novice: 0.016, commercial: 0.016, note: String(localized: "Lab tolerance only — effectively zero")),
        .init(countryCode: "SA", name: String(localized: "Saudi Arabia"),    general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Alcohol prohibited")),
        .init(countryCode: "RS", name: String(localized: "Serbia"),          general: 0.02, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "SG", name: String(localized: "Singapore"),       general: 0.08, novice: 0.08, commercial: 0.08, note: nil),
        .init(countryCode: "SK", name: String(localized: "Slovakia"),        general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "ZA", name: String(localized: "South Africa"),    general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "ES", name: String(localized: "Spain"),           general: 0.05, novice: 0.03, commercial: 0.03, note: nil),
        .init(countryCode: "SE", name: String(localized: "Sweden"),          general: 0.02, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "CH", name: String(localized: "Switzerland"),     general: 0.05, novice: 0.01, commercial: 0.01, note: nil),
        .init(countryCode: "TH", name: String(localized: "Thailand"),        general: 0.05, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "TR", name: String(localized: "Türkiye"),         general: 0.05, novice: 0.00, commercial: 0.00, note: nil),
        .init(countryCode: "UA", name: String(localized: "Ukraine"),         general: 0.02, novice: 0.02, commercial: 0.02, note: nil),
        .init(countryCode: "AE", name: String(localized: "United Arab Emirates"), general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "GB", name: String(localized: "United Kingdom"),  general: 0.08, novice: 0.08, commercial: 0.08, note: String(localized: "Scotland 0.05; rest 0.08")),
        .init(countryCode: "US", name: String(localized: "United States"),   general: 0.08, novice: 0.02, commercial: 0.04, note: String(localized: "Utah 0.05; under-21 zero tolerance")),
        .init(countryCode: "UY", name: String(localized: "Uruguay"),         general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
        .init(countryCode: "VN", name: String(localized: "Vietnam"),         general: 0.00, novice: 0.00, commercial: 0.00, note: String(localized: "Zero tolerance")),
    ]

    static func find(_ countryCode: String?) -> LegalBACLimit? {
        guard let cc = countryCode?.uppercased() else { return nil }
        return all.first { $0.countryCode == cc }
    }

    // First-launch detection. Reads Locale.current.region with a fallback to
    // the older regionCode API. Returns the matched LegalBACLimit if we have
    // an entry for that country, else nil.
    static func detectFromLocale() -> LegalBACLimit? {
        let code: String?
        if #available(iOS 16, *) {
            code = Locale.current.region?.identifier
        } else {
            code = Locale.current.regionCode
        }
        return find(code)
    }
}

extension UserProfile {
    var legalBACLimit: LegalBACLimit? { LegalBACLimits.find(countryCode) }
    var resolvedBACLimit: Double { legalBACLimit?.limit(for: driverType) ?? bacLimit }
}
