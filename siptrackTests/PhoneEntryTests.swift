//
//  PhoneEntryTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

/// "Add your number": what the fields keep of what is typed, and when a billed SMS goes out.
// @MainActor: see CeilingCrossingTests.
@MainActor
struct PhoneEntryTests {

    // MARK: - The fields

    @Test func onlyAsciiDigitsAreKept() {
        #expect(PhoneEntry.digits("+52 (55) 1234-5678") == "525512345678")
        #expect(PhoneEntry.digits("٣٤٥ abc") == "")
    }

    @Test func theCodeKeepsSixDigits() {
        #expect(PhoneEntry.code("12 34 56 78") == "123456")
        #expect(PhoneEntry.code("12a3") == "123")
        #expect(PhoneEntry.code("") == "")
    }

    @Test func aTypedNumberIsFormattedForItsCountry() {
        #expect(PhoneEntry.formatted("5512345678", region: "MX") == "55 1234 5678")
        #expect(PhoneEntry.formatted("no digits", region: "MX") == "")
    }

    @Test func aNumberTypedWithoutCountryCodeKeepsTheCountry() {
        let entry = PhoneEntry.entry("5512345678", region: "MX")
        #expect(entry.region == "MX")
        #expect(entry.national == "55 1234 5678")
    }

    @Test func aPastedNumberWithItsCountryCodeSwitchesTheCountry() {
        let entry = PhoneEntry.entry("+52 55 1234 5678", region: "US")
        #expect(entry.region == "MX")
        #expect(PhoneEntry.digits(entry.national) == "5512345678")
    }

    @Test func anE164NumberSplitsIntoCountryAndNationalDigits() {
        let parts = PhoneEntry.parts(ofE164: "+525512345678")
        #expect(parts?.region == "MX")
        #expect(parts?.digits == "5512345678")
        #expect(PhoneEntry.parts(ofE164: "5512345678") == nil)
    }

    // MARK: - When a code is texted

    @Test func theAccountsOwnNumberGetsNoCode() {
        #expect(PhoneEntry.codeRequest(for: "+525512345678", accountPhone: "+525512345678",
                                       codeSentTo: nil, resendWait: 0) == .alreadyYours)
    }

    @Test func aFreshCodeIsReusedForTheSameNumber() {
        #expect(PhoneEntry.codeRequest(for: "+525512345678", accountPhone: nil,
                                       codeSentTo: "+525512345678", resendWait: 12) == .reuseSentCode)
    }

    @Test func aNewCodeGoesOutOnceResendUnlocksOrForAnotherNumber() {
        #expect(PhoneEntry.codeRequest(for: "+525512345678", accountPhone: nil,
                                       codeSentTo: "+525512345678", resendWait: 0) == .send)
        #expect(PhoneEntry.codeRequest(for: "+525512345678", accountPhone: "+14155552671",
                                       codeSentTo: "+14155552671", resendWait: 12) == .send)
        #expect(PhoneEntry.codeRequest(for: "+525512345678", accountPhone: nil,
                                       codeSentTo: nil, resendWait: 12) == .send)
    }

    // MARK: - Resend

    @Test func resendCountsDownInWholeSeconds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(ResendCountdown.delay), now: now) == 30)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(0.2), now: now) == 1)
        #expect(ResendCountdown.seconds(until: now.addingTimeInterval(-5), now: now) == 0)
    }
}
