import Foundation

/// What finding friends keeps on this phone, per account: the last contacts check, for 24
/// hours, and which contacts were invited, for 7 days.
@MainActor
protocol FriendsLocalStore {
    /// Nil when there is no saved check, or it is older than 24 h, or it was made with
    /// another number.
    func contactCheck(uid: String, now: Date, currentPhone: String?) -> ContactMatchResult?
    func saveContactCheck(_ result: ContactMatchResult, uid: String, phone: String, now: Date)
    func clearContactCheck(uid: String)
    func invitedContactIDs(uid: String, now: Date) -> Set<String>
    func markInvited(contactID: String, uid: String)
}

/// `FriendsLocalStore` over `ContactMatchCache` and `Invite`, with their keys and format.
struct DefaultsFriendsLocalStore: FriendsLocalStore {
    func contactCheck(uid: String, now: Date, currentPhone: String?) -> ContactMatchResult? {
        let cache = ContactMatchCache.load(uid: uid, now: now)
        guard ContactMatchCache.isFresh(cache, now: now, currentPhone: currentPhone) else { return nil }
        return cache?.result
    }

    func saveContactCheck(_ result: ContactMatchResult, uid: String, phone: String, now: Date) {
        ContactMatchCache.save(ContactMatchCache(result: result, checkedAt: now, ownerPhone: phone), uid: uid)
    }

    func clearContactCheck(uid: String) {
        ContactMatchCache.clear(uid: uid)
    }

    func invitedContactIDs(uid: String, now: Date) -> Set<String> {
        Invite.invitedContactIDs(uid: uid, now: now)
    }

    func markInvited(contactID: String, uid: String) {
        Invite.markInvited(contactID: contactID, uid: uid)
    }
}
