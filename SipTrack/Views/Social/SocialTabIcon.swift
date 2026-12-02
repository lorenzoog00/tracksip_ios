import SwiftUI
import UIKit

/// Shows a notice for a social-screen failure that has no inline spot.
func showSocialNotice(title: String, message: String) {
    NoticeCenter.shared.show(Notice(
        icon: "exclamationmark.triangle.fill",
        tone: .danger,
        title: title,
        message: message,
        actions: [NoticeAction("OK") {}]
    ))
}
