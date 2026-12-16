//
//  QRCodeTests.swift
//  siptrackTests
//

import Testing
import UIKit
@testable import siptrack

/// The QR code of a profile link, and the brand as the invite text writes it.
struct QRCodeTests {
    @Test func aLinkGivesASquareImageOfAtLeastTheSide() throws {
        let link = FriendLink.shareURL(for: "lalo").absoluteString
        let image = try #require(QRCode.image(for: link, side: 200))
        #expect(image.size.width == image.size.height)
        #expect(image.size.width >= 200)
    }

    @Test func inviteTextSaysTracksip() {
        for spanish in [true, false] {
            let text = Invite.message(username: "lalo", spanish: spanish)
            #expect(text.contains("Tracksip"))
            #expect(!text.contains("TrackSip"))
        }
    }
}
