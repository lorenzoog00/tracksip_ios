import Foundation

/// How an invite to a contact goes out: WhatsApp when it is installed, else Messages when
/// this phone can send texts, else the share sheet.
nonisolated enum InviteChannel: Equatable {
    case whatsApp
    case messages
    case share

    static func choose(canOpenWhatsApp: Bool, canSendText: Bool) -> InviteChannel {
        if canOpenWhatsApp { return .whatsApp }
        if canSendText { return .messages }
        return .share
    }
}
