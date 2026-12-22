import SwiftUI
import Testing
import UIKit
@testable import siptrack

/// Draws the notices as a screen shows them, through `NoticeCenter` and a notice host over a
/// phone-sized screen, at the default text size and at AX3, into `notices/` of the
/// `screenshots` artifact. The toast is `PostingScreenshotTests`'.
@Suite(.serialized)
@MainActor
struct NoticeScreenshotTests {
    @Test func rendersEveryKind() async throws {
        let scene = try await ScreenshotRig.windowScene()
        let directory = try ScreenshotRig.outputDirectory("notices")
        let notices: [(name: String, notice: Notice)] = [
            ("confirm", Notice(icon: "moon.stars.fill", title: "End the night?",
                               message: "Your drinks are saved and the summary opens.",
                               actions: [NoticeAction("End Night"), NoticeAction("Keep going", kind: .quiet)])),
            ("destructive", Notice(icon: "trash.fill", tone: .danger, title: "Delete this night?",
                                   message: "Its drinks and photos go too. This can't be undone.",
                                   actions: [NoticeAction("Delete", kind: .destructive),
                                             NoticeAction("Cancel", kind: .quiet)])),
            ("field", Notice(icon: "drop.fill", tone: .water, title: "How many milliliters?",
                             field: NoticeField(placeholder: "330", isSecure: false, keyboardType: .numberPad),
                             actions: [NoticeAction("Add") { }, NoticeAction("Cancel", kind: .quiet)])),
            ("failure", .failure("Couldn't save", message: "Check your connection and try again.")),
        ]
        for entry in notices {
            for size in ScreenshotRig.sizes {
                NoticeCenter.shared.show(entry.notice)
                let page = AnyView(Color.clear.frame(height: ScreenshotRig.phoneHeight).rootNoticeHost())
                let image = try await ScreenshotRig.render(page, text: size.text, in: scene)
                NoticeCenter.shared.dismiss()
                try ScreenshotRig.save(image, as: "\(entry.name)-\(size.name).png", in: directory)
            }
        }
    }
}
