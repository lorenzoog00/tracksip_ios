//
//  UsernameHintTests.swift
//  siptrackTests
//

import Testing
@testable import siptrack

/// The line under the username field says what the server will refuse before it is sent.
@MainActor
struct UsernameHintTests {
    @Test func anEmptyFieldExplainsTheRules() {
        let line = UsernameHint.line(for: "")
        #expect(line.text == "3-20 characters: lowercase letters, numbers, . and _")
        #expect(!line.isProblem)
    }

    @Test func lengthIsCheckedFirst() {
        let short = UsernameHint.line(for: "AB")
        #expect(short.text == "Too short. Use at least 3 characters.")
        #expect(short.isProblem)
        let long = UsernameHint.line(for: String(repeating: "a", count: 21))
        #expect(long.text == "Too long. Use at most 20 characters.")
        #expect(long.isProblem)
    }

    @Test func onlyLowercaseLettersNumbersDotAndUnderscorePass() {
        let capitals = UsernameHint.line(for: "Lorenzo")
        #expect(capitals.text == "Only lowercase letters, numbers, . and _ are allowed.")
        #expect(capitals.isProblem)
        #expect(UsernameHint.line(for: "lo-renzo").isProblem)
        let good = UsernameHint.line(for: "lorenzo_g.00")
        #expect(good.text == "Looks good.")
        #expect(!good.isProblem)
    }

    @Test func theLineAgreesWithTheFriendLinkRule() {
        for name in ["abc", "a.b_c", "abcdefghijklmnopqrst", "ab", "ABC", "añb", "a b c"] {
            #expect(UsernameHint.line(for: name).isProblem == !FriendLink.isValid(name), "\(name)")
        }
    }
}
