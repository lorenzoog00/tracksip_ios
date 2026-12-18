import Foundation

/// What "Add your number" (`AddPhoneView`) does with what is typed, and when it texts a code.
enum PhoneEntry {
    static let codeLength = 6

    /// What "Send code" does with a valid number.
    enum CodeRequest: Equatable {
        case alreadyYours
        /// Back to the code still fresh for this number, without another SMS.
        case reuseSentCode
        case send
    }

    static func digits(_ text: String) -> String {
        text.filter { character in character.isASCII && character.isWholeNumber }
    }

    /// The code field's text: digits only, at most six.
    static func code(_ typed: String) -> String {
        String(digits(typed).prefix(codeLength))
    }

    /// The number field's text, formatted as typed for `region`.
    static func formatted(_ typed: String, region: String) -> String {
        let typedDigits = digits(typed)
        return typedDigits.isEmpty ? "" : PhoneNumbers.formattedPartial(typedDigits, region: region)
    }

    /// The country and the number field's text after `typed`. A pasted or autofilled number
    /// that carries its country code ("+52 55 1234 5678") switches the country to match.
    static func entry(_ typed: String, region: String) -> (region: String, national: String) {
        if typed.hasPrefix("+"),
           let full = PhoneNumbers.normalize(typed, defaultRegion: region),
           let found = parts(ofE164: full) {
            return (found.region, PhoneNumbers.formattedPartial(found.digits, region: found.region))
        }
        return (region, formatted(typed, region: region))
    }

    /// The country and national digits of an E.164 number, when the country is one the
    /// picker offers: "+525512345678" → ("MX", "5512345678").
    static func parts(ofE164 number: String) -> (region: String, digits: String)? {
        guard let detected = PhoneNumbers.region(ofE164: number),
              let match = PhoneNumbers.countries.first(where: { $0.region == detected }) else { return nil }
        return (detected, String(number.dropFirst(1 + String(match.dialCode).count)))
    }

    /// Every code is a billed SMS, so none goes out for the number the account already has,
    /// nor again for the number whose code is still locked against a resend.
    static func codeRequest(for number: String, accountPhone: String?, codeSentTo: String?,
                            resendWait: Int) -> CodeRequest {
        if number == accountPhone { return .alreadyYours }
        if number == codeSentTo, resendWait > 0 { return .reuseSentCode }
        return .send
    }

    /// The check scales and fades in, with the success haptic, before the screen reports back.
    static func holdTheCheck() async {
        try? await Task.sleep(for: .milliseconds(650))
    }
}
