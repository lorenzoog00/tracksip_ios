//
//  SocialHubTests.swift
//  siptrackTests
//

import Testing
import Foundation
@testable import siptrack

@MainActor
struct SocialHubTests {
    @Test func appOpensOnSocial() {
        #expect(AppTab.launch == .social)
    }
}
