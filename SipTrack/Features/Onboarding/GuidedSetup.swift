import Foundation

/// The guided sign-up's steps, in the order they come. (Not `SetupStep`: that is the
/// Getting Started checklist's.)
nonisolated enum SignUpStep: Hashable {
    /// A username and an optional photo (`ChooseUsernameView`).
    case username
    /// Sex and weight, with height and birth year behind "Add height and birth year".
    case body
    /// The safety disclaimer and the Coach switch (`DisclaimerView`).
    case disclaimer
    /// "Add your number", with "Not now" (`AddPhoneView`).
    case phone
}

/// Which steps a signed-in account still needs, and the rules of the body step's fields.
/// Pure, so it is tested.
nonisolated enum GuidedSetup {
    /// The steps left for this account, in order. A step already done is left out: a
    /// returning account with a username skips the first, and an accepted disclaimer
    /// means the body step came before it. With `profileKnown` false (offline, or the
    /// profile listener failed) the username is left to Social, which asks once it
    /// connects: sign-up never waits on the network for it.
    static func steps(profileKnown: Bool, hasUsername: Bool, bodyDone: Bool,
                      disclaimerAccepted: Bool, phoneDone: Bool) -> [SignUpStep] {
        var steps: [SignUpStep] = []
        if profileKnown && !hasUsername { steps.append(.username) }
        if !bodyDone && !disclaimerAccepted { steps.append(.body) }
        if !disclaimerAccepted { steps.append(.disclaimer) }
        if !phoneDone { steps.append(.phone) }
        return steps
    }

    /// Back is offered only onto the body step. A username is claimed on the server and
    /// an accepted disclaimer is saved, so going back to either would undo nothing.
    static func canGoBack(from index: Int, in plan: [SignUpStep]) -> Bool {
        guard index > 0, index < plan.count else { return false }
        return plan[index - 1] == .body
    }

    /// Kilograms, typed with a point or a comma; nil unless 30–300.
    static func weightKg(_ text: String) -> Double? {
        guard let kg = number(text), kg >= 30, kg <= 300 else { return nil }
        return kg
    }

    /// Centimetres; nil when empty or outside 100–250.
    static func heightCm(_ text: String) -> Double? {
        guard let cm = number(text), cm >= 100, cm <= 250 else { return nil }
        return cm
    }

    /// nil when empty, or not a year from 1901 up to last year.
    static func birthYear(_ text: String, currentYear: Int) -> Int? {
        guard let year = Int(text.trimmingCharacters(in: .whitespaces)),
              year > 1900, year < currentYear else { return nil }
        return year
    }

    /// An optional field left empty is fine; one holding something unreadable keeps
    /// Continue off, rather than being dropped without a word.
    static func optionalEntryIsValid(_ text: String, hasValue: Bool) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty || hasValue
    }

    /// Up to 8 s for Social's first answer before the username is left to it.
    static let planWait: Duration = .seconds(8)
    private static let planPoll: Duration = .milliseconds(100)

    /// Returns once `ready` holds or `planWait` has passed, checking every 100 ms; false
    /// when the task was cancelled first. Here rather than in the view, so the screen
    /// owns no clock.
    @MainActor
    static func waitForPlan(until ready: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: planWait)
        while !ready() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: planPoll)
            if Task.isCancelled { return false }
        }
        return !Task.isCancelled
    }

    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// What the guided sign-up asks about the body, held by the flow so Back from the
/// disclaimer finds it as typed.
struct AboutYouEntry: Equatable {
    enum Field { case weight, height, birthYear }

    var sex: Sex = .male
    var weight = ""
    var height = ""
    var birthYear = ""
    /// Height and birth year are shown.
    var showsMore = false

    var weightKg: Double? { GuidedSetup.weightKg(weight) }
    var heightCm: Double? { GuidedSetup.heightCm(height) }

    func birthYearValue(currentYear: Int) -> Int? {
        GuidedSetup.birthYear(birthYear, currentYear: currentYear)
    }

    /// Continue needs a weight the estimate can use; height and birth year may stay empty.
    func isValid(currentYear: Int) -> Bool {
        weightKg != nil && problem(with: .height, currentYear: currentYear) == nil
            && problem(with: .birthYear, currentYear: currentYear) == nil
    }

    /// Why a field's text is not accepted, or nil. An empty field says nothing yet.
    func problem(with field: Field, currentYear: Int) -> String? {
        let check: (text: String, accepted: Bool, message: String) = switch field {
        case .weight: (weight, weightKg != nil, String(localized: "Enter a weight between 30 and 300 kg."))
        case .height: (height, heightCm != nil, String(localized: "Enter a height between 100 and 250 cm."))
        case .birthYear: (birthYear, birthYearValue(currentYear: currentYear) != nil, String(localized: "Enter a year like 1995."))
        }
        return GuidedSetup.optionalEntryIsValid(check.text, hasValue: check.accepted) ? nil : check.message
    }

    /// Writes what was entered onto `profile`; nothing without a usable weight.
    func write(to profile: inout UserProfile, currentYear: Int) {
        guard let weightKg else { return }
        profile.sex = sex
        profile.weightKg = weightKg
        if let heightCm { profile.heightCm = heightCm }
        if let year = birthYearValue(currentYear: currentYear) { profile.birthYear = year }
    }
}

/// What the guided sign-up has saved on this phone, per account, so a step finished
/// before the app was closed isn't asked again. The disclaimer and the number are known
/// from the account itself.
enum GuidedSetupProgress {
    static func bodyDone(uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: bodyKey(uid))
    }

    static func markBodyDone(uid: String) {
        UserDefaults.standard.set(true, forKey: bodyKey(uid))
    }

    private static func bodyKey(_ uid: String) -> String {
        "guidedSetupBodyDone.\(uid)"
    }
}
