//
//  FirestoreValueTests.swift
//  siptrackTests
//
//  The small readers that photo, activity and shared-night rows share. Each row type
//  used to carry its own copy.
//

import Testing
import Foundation
@testable import siptrack

struct FirestoreValueTests {

    @Test func onlyAnHttpsURLWithAHostIsAPhotoURL() {
        #expect(ThreadValue.httpsURL("https://cdn.example.com/a.jpg")?.host() == "cdn.example.com")
        #expect(ThreadValue.httpsURL("HTTPS://cdn.example.com/a.jpg") != nil)
        #expect(ThreadValue.httpsURL("http://cdn.example.com/a.jpg") == nil)
        #expect(ThreadValue.httpsURL("https:///a.jpg") == nil)
        #expect(ThreadValue.httpsURL("not a url") == nil)
        #expect(ThreadValue.httpsURL(42) == nil)
        #expect(ThreadValue.httpsURL(nil) == nil)
    }

    @Test func numbersComeBackInEveryShapeFirestoreUses() {
        #expect(ThreadValue.number(0.08) == 0.08)
        #expect(ThreadValue.number(3) == 3)
        #expect(ThreadValue.number(Int64(1_700_000_000_000)) == 1_700_000_000_000)
        #expect(ThreadValue.number(NSNumber(value: 2.5)) == 2.5)
        #expect(ThreadValue.number("3") == nil)
        #expect(ThreadValue.number(nil) == nil)
    }

    @Test func aPhotoIdIsLettersAndDigitsOnly() {
        #expect(PushRoute.isValidPhotoId("abc123XYZ"))
        #expect(!PushRoute.isValidPhotoId(""))
        #expect(!PushRoute.isValidPhotoId("a/b"))
        #expect(!PushRoute.isValidPhotoId("a_b"))
        #expect(!PushRoute.isValidPhotoId("ñandú"))
    }
}
