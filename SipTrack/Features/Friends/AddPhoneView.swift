import SwiftUI

/// "Add your number": an optional, SMS-verified phone number, used only to find
/// friends from contacts and never shown to anyone. One screen for onboarding,
/// the one-time Social prompt and the Social profile. Adding and changing a
/// number are the same flow: `confirmPhoneCode` links or replaces as needed.
///
/// `onFinish` runs exactly once: `true` after the number is verified (and the
/// check has played), `false` for "Not now". The presenter closes the screen.
struct AddPhoneView: View {
    @EnvironmentObject private var firebase: FirebaseManager
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let onFinish: (_ added: Bool) -> Void

    init(onFinish: @escaping (_ added: Bool) -> Void) {
        self.onFinish = onFinish
    }

    /// The check's pop, the one bounce on the screen: a number was verified.
    private static let checkPop = Animation.spring(response: 0.35, dampingFraction: 0.6)

    private enum Step { case number, code, done }
    private enum Field { case number, code }

    @State private var step: Step = .number
    @State private var region = PhoneNumbers.defaultRegion
    /// The number as typed, formatted for `region`.
    @State private var national = ""
    @State private var showCountryPicker = false
    /// The number the current code went to, and the id Firebase gave for it.
    /// Kept through "Change number", so asking again for the same number
    /// before Resend unlocks goes back to that code instead of a new SMS.
    @State private var sentTo: String?
    @State private var verificationID: String?
    @State private var code = ""
    @State private var resendAt = Date.distantPast
    @State private var isWorking = false
    /// A code is being checked and the number linked: the one request that
    /// "Not now" must not race.
    @State private var isConfirming = false
    @State private var errorMessage: String?
    /// A non-error line, such as a resent code.
    @State private var notice: String?
    @State private var checkShown = false
    /// Guards `onFinish` so it never runs twice.
    @State private var finished = false
    /// The saved code (see `restorePendingCode`) is looked for once per screen.
    @State private var restoreChecked = false
    @FocusState private var focus: Field?

    private var country: PhoneCountry? {
        PhoneNumbers.countries.first { $0.region == region }
    }

    /// Non-nil only for a valid number of the chosen country.
    private var e164: String? {
        PhoneNumbers.e164(national: national, region: region)
    }

    private var resendWait: Int {
        ResendCountdown.seconds(until: resendAt, now: Date())
    }

    var body: some View {
        OnboardingScrollingLayout {
            // Spaced as the layout spaces what it is given.
            VStack(alignment: .leading, spacing: DSSpacing.l) {
                switch step {
                case .number: numberStep
                case .code: codeStep
                case .done: doneStep
                }
            }
            .animation(DSMotion.fade, value: step)
            // A line under the field moves the buttons.
            .animation(reduceMotion ? DSMotion.fade : DSMotion.settle, value: [errorMessage, notice])
        }
        .onAppear { restorePendingCode() }
        .sheet(isPresented: $showCountryPicker) {
            CountryPickerView(selected: region) { picked in
                region = picked.region
            }
        }
        .onChange(of: national) { _, typed in
            errorMessage = nil
            let entry = PhoneEntry.entry(typed, region: region)
            if entry.region != region { region = entry.region }
            if entry.national != typed { national = entry.national }
        }
        .onChange(of: region) { _, newRegion in
            let formatted = PhoneEntry.formatted(national, region: newRegion)
            if formatted != national { national = formatted }
        }
        .onChange(of: code) { _, typed in codeChanged(typed) }
    }

    // MARK: - Steps

    @ViewBuilder
    private var numberStep: some View {
        OnboardingHeading(title: String(localized: "Find your friends"),
                          message: String(localized: "Tracksip has a social side: see friends' nights, react and comment. Add your number to find friends from your contacts. It's never shown to anyone."))

        HStack(spacing: DSSpacing.xs) {
            Button { showCountryPicker = true } label: {
                HStack(spacing: DSSpacing.xs) {
                    Text(verbatim: "\(country?.flag ?? "") +\(country?.dialCode ?? 0)")
                    Image(systemName: "chevron.down")
                        .dsText(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .onboardingField()
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(DSPlainButtonStyle())
            .accessibilityLabel("Country: \(country?.name ?? region), plus \(country?.dialCode ?? 0)")

            TextField("Phone number", text: $national)
                .keyboardType(.numberPad)
                .textContentType(.telephoneNumber)
                .focused($focus, equals: .number)
                .onboardingField()
        }
        .disabled(isWorking)

        messages

        VStack(spacing: DSSpacing.xs) {
            OnboardingPrimaryButton(String(localized: "Send code"), isLoading: isWorking) { sendCode() }
                .disabled(e164 == nil || isWorking)
            OnboardingFieldNote(String(localized: "We'll text you a code. Carrier rates may apply."), color: DSColor.textTertiary)
                .multilineTextAlignment(.center)
            notNowButton
        }
    }

    @ViewBuilder
    private var codeStep: some View {
        OnboardingHeading(title: String(localized: "Enter the code"),
                          message: String(localized: "We texted a 6-digit code to \(PhoneNumbers.formatted(sentTo ?? ""))."))

        // The field stays on while its code is checked, or the keyboard would drop and come
        // back for a wrong one. What is typed meanwhile is not taken.
        TextField("000000", text: Binding(get: { code }, set: { if !isConfirming { code = $0 } }))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($focus, equals: .code)
            .multilineTextAlignment(.center)
            .dsText(.title)
            .monospacedDigit()
            .onboardingField()
            .overlay(alignment: .trailing) {
                if isWorking {
                    ProgressView()
                        .tint(DSColor.textSecondary)
                        .padding(.trailing, DSSpacing.m)
                }
            }
            .animation(DSMotion.fade, value: isWorking)
            .disabled(isWorking && !isConfirming)
            .accessibilityLabel("6-digit code")
            .onAppear { focus = .code }

        messages

        VStack(spacing: DSSpacing.xs) {
            // Re-rendered every second for the countdown; nothing else polls.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = ResendCountdown.seconds(until: resendAt, now: context.date)
                Button(remaining > 0 ? "Resend code in \(remaining)s" : "Resend code") { resendCode() }
                    .buttonStyle(.dsSecondary)
                    .monospacedDigit()
                    .disabled(remaining > 0 || isWorking)
            }
            OnboardingTextButton(String(localized: "Change number")) { changeNumber() }
                .disabled(isWorking)
            notNowButton
        }
    }

    private var doneStep: some View {
        VStack(spacing: DSSpacing.m) {
            Image(systemName: "checkmark.circle.fill")
                .dsText(.display)
                .foregroundStyle(DSColor.success)
                .scaleEffect(checkShown || reduceMotion ? 1 : 0.4)
                .opacity(checkShown ? 1 : 0)
            Text("Number verified")
                .dsText(.title)
                .foregroundStyle(DSColor.textPrimary)
                .opacity(checkShown ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, DSSpacing.xl + DSSpacing.xl)
        .accessibilityElement(children: .combine)
        // Started once the step is on screen, so the check animates from small
        // and clear instead of arriving already in place.
        .onAppear {
            withAnimation(reduceMotion ? DSMotion.fade : Self.checkPop) {
                checkShown = true
            }
        }
    }

    // MARK: - Pieces

    @ViewBuilder private var messages: some View {
        if let errorMessage {
            OnboardingFieldError(errorMessage)
        } else if let notice {
            OnboardingFieldNote(notice)
        }
    }

    /// Off only while a code is being confirmed, so leaving can't race a number
    /// being linked. On while a code is being sent: that can hang (the silent
    /// check falling back to a reCAPTCHA page that never returns), and in
    /// onboarding this is the only way on. A send that lands after "Not now"
    /// is ignored (see `finished`).
    private var notNowButton: some View {
        OnboardingTextButton(String(localized: "Not now")) { finish(false) }
            .disabled(isConfirming)
    }

    /// Digits only, at most six, and the sixth submits.
    private func codeChanged(_ typed: String) {
        let digits = PhoneEntry.code(typed)
        if digits != typed {
            code = digits   // comes back through here, and submits then if complete
            return
        }
        if !digits.isEmpty { errorMessage = nil }
        if digits.count == PhoneEntry.codeLength { confirmCode() }
    }

    // MARK: - Actions

    private func sendCode() {
        guard let number = e164, !isWorking else { return }
        errorMessage = nil
        notice = nil
        switch PhoneEntry.codeRequest(for: number, accountPhone: firebase.phoneNumber,
                                      codeSentTo: verificationID == nil ? nil : sentTo,
                                      resendWait: resendWait) {
        case .alreadyYours:
            errorMessage = String(localized: "That's already your number.")
        case .reuseSentCode:
            focus = nil
            code = ""
            step = .code
        case .send:
            focus = nil
            isWorking = true
            Task {
                if await deliverCode(to: number) { step = .code }
                if !finished { isWorking = false }
            }
        }
    }

    private func resendCode() {
        guard let number = sentTo, !isWorking, resendWait == 0 else { return }
        isWorking = true
        errorMessage = nil
        notice = nil
        Task {
            if await deliverCode(to: number) { notice = String(localized: "We sent you a new code.") }
            guard !finished else { return }
            isWorking = false
            focus = .code
        }
    }

    /// Texts a code to `number`; false when it failed, or "Not now" came first and the
    /// screen is closing.
    private func deliverCode(to number: String) async -> Bool {
        do {
            let id = try await firebase.sendPhoneCode(to: number)
            guard !finished else { return false }
            let sentAt = Date()
            sentTo = number
            verificationID = id
            code = ""
            resendAt = sentAt.addingTimeInterval(ResendCountdown.delay)
            savePending(e164: number, verificationID: id, sentAt: sentAt)
            return true
        } catch {
            if !finished { errorMessage = FirebaseManager.phoneErrorText(error) }
            return false
        }
    }

    private func confirmCode() {
        guard code.count == PhoneEntry.codeLength, let id = verificationID, !isWorking else { return }
        let entered = code
        isWorking = true
        isConfirming = true
        errorMessage = nil
        notice = nil
        Task {
            let confirmed: Bool
            do {
                try await firebase.confirmPhoneCode(entered, verificationID: id)
                confirmed = true
            } catch {
                playHaptic(.warning)
                errorMessage = FirebaseManager.phoneErrorText(error)
                code = ""
                confirmed = false
            }
            isWorking = false
            isConfirming = false
            if confirmed { await showSuccess() } else { focus = .code }
        }
    }

    /// Back to the number step. The code already sent stays valid (see `sentTo`).
    private func changeNumber() {
        guard !isWorking else { return }
        step = .number
        code = ""
        errorMessage = nil
        notice = nil
        focus = .number
    }

    /// The check plays, then the screen reports back.
    private func showSuccess() async {
        focus = nil
        step = .done
        playHaptic(.success)
        await PhoneEntry.holdTheCheck()
        finish(true)
    }

    private func finish(_ added: Bool) {
        guard !finished else { return }
        finished = true
        PendingPhoneVerification.clear()
        onFinish(added)
    }

    // MARK: - Code kept across app restarts

    /// Kept on the phone so the code survives iOS closing the app while the
    /// user fetches the SMS (see `restorePendingCode`).
    private func savePending(e164 number: String, verificationID id: String, sentAt: Date) {
        guard let uid = firebase.currentUserId() else { return }
        PendingPhoneVerification.save(
            PendingPhoneVerification(uid: uid, e164: number, verificationID: id, sentAt: sentAt)
        )
    }

    /// Back on the code step for a code this account was texted under ten
    /// minutes ago, instead of another billed SMS. Once per screen, and only
    /// before anything is typed; a saved code that can't come back is removed.
    private func restorePendingCode() {
        guard !restoreChecked else { return }
        restoreChecked = true
        guard step == .number, national.isEmpty, sentTo == nil else { return }
        guard let pending = PendingPhoneVerification.load(),
              PendingPhoneVerification.isRestorable(pending, uid: firebase.currentUserId(),
                                                    accountPhone: firebase.phoneNumber, now: Date()) else {
            PendingPhoneVerification.clear()
            return
        }
        // The field shows the number again, for "Change number". A country the
        // picker doesn't offer leaves it empty; the code step works without it.
        if let parts = PhoneEntry.parts(ofE164: pending.e164) {
            region = parts.region
            national = PhoneNumbers.formattedPartial(parts.digits, region: parts.region)
        }
        sentTo = pending.e164
        verificationID = pending.verificationID
        code = ""
        resendAt = pending.sentAt.addingTimeInterval(ResendCountdown.delay)
        step = .code
    }
}
