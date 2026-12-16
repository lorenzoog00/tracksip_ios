//
//  InviteChannelTests.swift
//  siptrackTests
//

import Testing
@testable import siptrack

/// How an invite to a contact goes out: WhatsApp, else Messages, else the share sheet.
struct InviteChannelTests {
    @Test func firstAvailableChannel() {
        #expect(InviteChannel.choose(canOpenWhatsApp: true, canSendText: true) == .whatsApp)
        #expect(InviteChannel.choose(canOpenWhatsApp: true, canSendText: false) == .whatsApp)
        #expect(InviteChannel.choose(canOpenWhatsApp: false, canSendText: true) == .messages)
        #expect(InviteChannel.choose(canOpenWhatsApp: false, canSendText: false) == .share)
    }
}
