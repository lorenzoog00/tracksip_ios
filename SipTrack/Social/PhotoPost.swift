import Foundation

/// One photo posted to a night: `night_photos/{owner}/nights/{startedAt}/photos/{id}`.
/// `mainURL` is the big photo as posted and `insetURL` the small one, when there was one.
/// Either camera can be either: the one big in the camera when the shutter fired is the
/// main photo. A viewer can swap them on their own screen.
nonisolated struct PhotoPost: Identifiable, Equatable {
    var id: String
    var owner: String
    /// The shared night's start in ms, exactly as its `started_at`.
    var startedAt: Int64
    var takenAt: Date
    var mainURL: URL
    var insetURL: URL?
    /// The light copies the server makes for the feed: `main_feed_url` (long side at most
    /// 1080 px) and `inset_feed_url` (1080 px too, since a tap swaps it into the full frame),
    /// fewer bytes than the photos as posted. nil on older posts and from a server that doesn't make them yet:
    /// the feed then loads the photos as posted (`feedMain`, `feedInset`).
    var mainFeedURL: URL? = nil
    var insetFeedURL: URL? = nil
    /// The big photo shrunk to a JPEG of at most 32 px a side (`preview`, base64 in the doc),
    /// drawn blurred the moment the post shows, so it never sits as a dark box while the
    /// photo loads. nil on older posts.
    var preview: Data? = nil
    var drinkName: String?
    var drinkIcon: String?
    var drinkNumber: Int
    var bac: Double?

    /// The big photo as the feed loads it: its light copy when there is one. Whatever opens
    /// a photo whole uses `mainURL`, the photo as posted.
    var feedMain: FeedPhotoSource {
        FeedPhotoSource(url: mainFeedURL ?? mainURL, postedURL: mainURL)
    }

    /// The small photo as the feed loads it, when there is one: a light copy alone, without
    /// the photo as posted, is no inset.
    var feedInset: FeedPhotoSource? {
        guard let insetURL else { return nil }
        return FeedPhotoSource(url: insetFeedURL ?? insetURL, postedURL: insetURL)
    }

    /// Both photos, the big one first: what loading the post ahead of its row loads.
    var feedPhotos: [FeedPhotoSource] {
        guard let feedInset else { return [feedMain] }
        return [feedMain, feedInset]
    }

    /// A photo doc from Firestore, or `postNightPhoto`'s answer: both use snake_case keys
    /// and `taken_at` in ms (or the Date a Firestore Timestamp is read as). Missing optionals come
    /// as absent keys or NSNull. nil without an https `main_url` or a finite `taken_at`;
    /// an unusable `inset_url` only drops the inset, and an unusable light copy or preview
    /// only drops that (the feed falls back to the photos as posted). Docs are written by
    /// the server, but numbers are still range-checked so nothing here can trap later.
    static func parse(_ dict: [String: Any], id: String, owner: String, startedAt: Int64) -> PhotoPost? {
        guard let mainURL = ThreadValue.httpsURL(dict["main_url"]),
              let takenAt = ThreadValue.date(dict["taken_at"]),
              takenAt.timeIntervalSince1970.isFinite
        else { return nil }
        let bac = ThreadValue.number(dict["bac"]).flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        let drinkNumber = ThreadValue.number(dict["drink_number"])
            .flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? Int($0) : nil } ?? 0
        return PhotoPost(
            id: id,
            owner: owner,
            startedAt: startedAt,
            takenAt: takenAt,
            mainURL: mainURL,
            insetURL: ThreadValue.httpsURL(dict["inset_url"]),
            mainFeedURL: ThreadValue.httpsURL(dict["main_feed_url"]),
            insetFeedURL: ThreadValue.httpsURL(dict["inset_feed_url"]),
            preview: previewData(dict["preview"]),
            drinkName: dict["drink_name"] as? String,
            drinkIcon: dict["drink_icon"] as? String,
            drinkNumber: drinkNumber,
            bac: bac
        )
    }

    /// The longest `preview` read. A 32 px JPEG is about 1 KB, under 2,000 characters of
    /// base64: anything near this is no preview, and is never decoded.
    static let previewMaxCharacters = 16_000

    /// `preview` as the server writes it: a tiny JPEG in base64, with no `data:` prefix (one
    /// is still read). nil when it is missing, isn't base64, or is too big to be a preview.
    static func previewData(_ value: Any?) -> Data? {
        guard var text = value as? String, !text.isEmpty, text.utf8.count <= previewMaxCharacters else { return nil }
        if text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") {
            text = String(text[text.index(after: comma)...])
        }
        guard let data = Data(base64Encoded: text), !data.isEmpty else { return nil }
        return data
    }
}

/// One of a post's two photos as the feed loads it (`FeedPhotoLoader`).
nonisolated struct FeedPhotoSource: Equatable {
    /// What the feed loads: the light copy made for the feed, else the photo as posted.
    var url: URL
    /// The photo as posted: mine just uploaded are kept under it (`PostedPhotoCache`).
    var postedURL: URL
}

/// What `postNightPhoto` is sent. `photoId` is made once, when the photo is taken, so a
/// retry after a lost answer posts nothing twice (the server returns the stored post).
nonisolated struct PostPayload: Equatable {
    var photoId: String
    var startedAt: Int64
    var takenAt: Date
    /// The big photo as posted (`PostJPEG.mainJPEG`).
    var mainJpeg: Data
    /// The small photo (`PostJPEG.insetJPEG`), when there is one.
    var insetJpeg: Data?
    var drinkName: String?
    var drinkIcon: String?
    var drinkNumber: Int
    var bac: Double?

    /// The callable's `data`. Optional fields are left out when there is nothing to send.
    /// The stamp is clamped to the server's limits here too, for a post queued before they
    /// were applied at the shot.
    var callableData: [String: Any] {
        let stamp = PhotoStamp(drinkName: drinkName, drinkIcon: drinkIcon, drinkNumber: drinkNumber, bac: bac)
            .clampedToServerLimits()
        var data: [String: Any] = [
            "photoId": photoId,
            "startedAt": startedAt,
            "takenAt": SharedNight.ms(takenAt),
            "mainJpegBase64": mainJpeg.base64EncodedString(),
            "drinkNumber": stamp.drinkNumber
        ]
        if let insetJpeg { data["insetJpegBase64"] = insetJpeg.base64EncodedString() }
        if let drinkName = stamp.drinkName { data["drinkName"] = drinkName }
        if let drinkIcon = stamp.drinkIcon { data["drinkIcon"] = drinkIcon }
        if let bac = stamp.bac { data["bac"] = bac }
        return data
    }
}

/// The client-made post id: 20 random characters from [A-Za-z0-9], like a Firestore id.
nonisolated enum PhotoPostId {
    static let length = 20
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")

    static func make() -> String {
        String((0..<length).compactMap { _ in alphabet.randomElement() })
    }

    static func isValid(_ id: String) -> Bool {
        id.count == length && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}

/// Waking `postNightPhoto` as a night camera opens, or the app comes back with a night
/// running, so the post a moment later lands on a warm server: at most once a minute.
nonisolated enum PostWarmUp {
    static let spacing: TimeInterval = 60

    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= spacing || now < last
    }
}
