import Foundation
import UIKit
import CoreGraphics
import ImageIO

/// Loads the feed's photos in place of AsyncImage, so they show fast however many friends
/// post. Each is decoded once, off the main thread, at the size the card draws it, and kept
/// in memory, so scrolling back never loads it again; the file stays on disk in
/// `URLCache.shared` (sized at launch), so a later launch doesn't download it again. A URL
/// downloads once at a time however many ask for it (its card, the feed loading ahead), and
/// a load nobody waits for any more (its row scrolled away) still finishes, into memory, for
/// when the row comes back.
nonisolated final class FeedPhotoLoader: @unchecked Sendable {
    static let shared = FeedPhotoLoader()

    /// The preview's long side as drawn and blurred: twice the 32 px it comes at, so the
    /// blur is smooth before the photo's whole frame stretches it.
    static let previewSide = 64

    private let lock = NSLock()
    /// Photos decoded at the size drawn, by `key`. They cost their bytes, so memory, not a
    /// count, decides how many stay (about twenty big ones), and NSCache lets them go when
    /// memory runs short.
    private let images = NSCache<NSString, UIImage>()
    /// Previews decoded and blurred, by the photo as posted.
    private let previews = NSCache<NSString, UIImage>()
    /// Previews that turned out not to be images: never decoded again.
    private var badPreviews: Set<String> = []
    /// Downloads under way, by URL, and loads (a download, then a decode), by `key`. Each
    /// takes itself out when done, by its token, never a newer one under the same key.
    private var downloads: [URL: Download] = [:]
    private var loads: [String: Load] = [:]

    private nonisolated struct Download {
        let token: UUID
        let task: Task<Data, Error>
    }

    private nonisolated struct Load {
        let token: UUID
        let task: Task<UIImage, Error>
    }

    private nonisolated enum LoadError: Error {
        /// No 2xx answer with a body.
        case badResponse
        /// Bytes ImageIO can't read as an image.
        case undecodable
    }

    init() {
        images.totalCostLimit = 150 * 1024 * 1024
        previews.countLimit = 300
    }

    /// The pixels a post's photos are decoded to fill: the card's 3:4 frame at the screen's
    /// scale. The card and the feed loading ahead both start from the photo's width, so they
    /// ask for the same size and share one load. Zero while the width isn't known.
    static func pixels(forWidth width: CGFloat, scale: CGFloat) -> CGSize {
        guard width.isFinite, scale.isFinite, width > 0, scale > 0 else { return .zero }
        let pixelWidth = min(width * scale, 10_000)
        return CGSize(width: pixelWidth.rounded(), height: (pixelWidth * 4 / 3).rounded())
    }

    /// What a photo is kept under: its URL and the pixels it was decoded to fill.
    static func key(_ url: URL, pixels: CGSize) -> String {
        "\(whole(pixels.width))x\(whole(pixels.height)) \(url.absoluteString)"
    }

    /// A size as whole pixels, never trapping on a bad value.
    private static func whole(_ value: CGFloat) -> Int {
        value.isFinite ? Int(min(max(value, 0), 100_000).rounded()) : 0
    }

    /// The photo at `url` already in memory at that size: drawn at once, with no load.
    func cachedImage(for url: URL, pixels: CGSize) -> UIImage? {
        images.object(forKey: Self.key(url, pixels: pixels) as NSString)
    }

    /// The photo at `url` decoded to fill `pixels`: from memory, else from its load under way,
    /// else from a new one. A caller that stops waiting doesn't stop the load (others may
    /// be waiting on it too): it still lands in memory.
    func image(for url: URL, pixels: CGSize) async throws -> UIImage {
        if let image = cachedImage(for: url, pixels: pixels) { return image }
        return try await load(url, pixels: pixels, priority: .userInitiated).value
    }

    /// Starts loading the photos of posts the feed is about to show, behind those on screen,
    /// and gets their previews ready. Skips mine just uploaded (drawn from `PostedPhotoCache`)
    /// and anything in memory or under way already.
    func prefetch(_ posts: [PhotoPost], pixels: CGSize) {
        guard pixels.width >= 1, pixels.height >= 1 else { return }
        for post in posts {
            for photo in post.feedPhotos
            where PostedPhotoCache.shared.image(for: photo.postedURL) == nil
                && cachedImage(for: photo.url, pixels: pixels) == nil {
                _ = load(photo.url, pixels: pixels, priority: .utility)
            }
            let postedURL = post.mainURL
            if let preview = post.preview, previews.object(forKey: postedURL.absoluteString as NSString) == nil {
                Task.detached(priority: .utility) { [self] in
                    _ = self.previewImage(preview, for: postedURL)
                }
            }
        }
    }

    /// The preview `data` of the photo posted at `url`, decoded and blurred once, then from
    /// memory. nil when it isn't an image.
    func previewImage(_ data: Data, for url: URL) -> UIImage? {
        let key = url.absoluteString
        if let image = previews.object(forKey: key as NSString) { return image }
        guard !isBadPreview(key) else { return nil }
        guard let image = Self.blurredPreview(data) else {
            markBadPreview(key)
            return nil
        }
        previews.setObject(image, forKey: key as NSString)
        return image
    }

    /// Signed out: nothing of that account's feed stays in memory.
    func removeAll() {
        images.removeAllObjects()
        previews.removeAllObjects()
        lock.lock()
        defer { lock.unlock() }
        badPreviews.removeAll()
    }

    /// The load of `url` at `pixels`: the one under way, or a new one. Detached, so a caller
    /// that stops waiting never cuts it short, and off the main thread, decode included.
    private func load(_ url: URL, pixels: CGSize, priority: TaskPriority) -> Task<UIImage, Error> {
        let key = Self.key(url, pixels: pixels)
        lock.lock()
        defer { lock.unlock() }
        if let existing = loads[key] { return existing.task }
        let token = UUID()
        let task = Task.detached(priority: priority) { [self] () async throws -> UIImage in
            defer { self.finishLoad(key, token: token) }
            let data = try await self.download(url, priority: priority).value
            guard let image = FeedPhotoLoader.decode(data, filling: pixels) else {
                // Not a photo, though the answer said it was (a Wi-Fi login page answers
                // anything): never kept, so a retry asks again.
                URLCache.shared.removeCachedResponse(for: FeedPhotoLoader.photoRequest(url))
                throw LoadError.undecodable
            }
            self.images.setObject(image, forKey: key as NSString, cost: FeedPhotoLoader.cost(of: image))
            return image
        }
        loads[key] = Load(token: token, task: task)
        return task
    }

    /// The download of `url`: the one under way, or a new one.
    private func download(_ url: URL, priority: TaskPriority) -> Task<Data, Error> {
        lock.lock()
        defer { lock.unlock() }
        if let existing = downloads[url] { return existing.task }
        let token = UUID()
        let task = Task.detached(priority: priority) { [self] () async throws -> Data in
            defer { self.finishDownload(url, token: token) }
            return try await FeedPhotoLoader.fetch(url)
        }
        downloads[url] = Download(token: token, task: task)
        return task
    }

    private func finishLoad(_ key: String, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if loads[key]?.token == token { loads[key] = nil }
    }

    private func finishDownload(_ url: URL, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if downloads[url]?.token == token { downloads[url] = nil }
    }

    private func isBadPreview(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return badPreviews.contains(key)
    }

    private func markBadPreview(_ key: String) {
        lock.lock()
        defer { lock.unlock() }
        badPreviews.insert(key)
    }

    /// How a photo is asked for. A post's photo never changes at its URL, so a copy on disk is
    /// used whatever its age, without asking the server again.
    private static func photoRequest(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
    }

    /// The bytes at `url`, from disk when they are there. An answer that isn't a photo is
    /// never kept, so a retry asks again.
    private static func fetch(_ url: URL) async throws -> Data {
        let request = photoRequest(url)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
            URLCache.shared.removeCachedResponse(for: request)
            throw LoadError.badResponse
        }
        return data
    }

    /// What a decoded photo costs in memory.
    private static func cost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// `data` decoded to fill `target` pixels, scaled to fill as the card draws it. ImageIO
    /// reads it straight at that size, so a 12 MP photo never sits whole in memory, and here
    /// rather than on the main thread the first time it is drawn. Never larger than the
    /// photo; whole when its size can't be read. nil when it isn't an image.
    static func decode(_ data: Data, filling target: CGSize) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let longSide = decodedLongSide(of: pixelSize(of: source), filling: target) {
            options[kCGImageSourceThumbnailMaxPixelSize] = longSide
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The long side to decode a photo of `size` at, so that scaled to fill it still covers
    /// `target` pixel for pixel; never more than its own. nil when either size is unknown.
    static func decodedLongSide(of size: CGSize?, filling target: CGSize) -> Int? {
        guard let size,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              target.width.isFinite, target.height.isFinite, target.width > 0, target.height > 0
        else { return nil }
        let scale = min(1, max(target.width / size.width, target.height / size.height))
        return max(1, Int((max(size.width, size.height) * scale).rounded()))
    }

    /// The photo's size as drawn, its orientation applied: nil when it can't be read.
    private static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else { return nil }
        // EXIF orientations 5 to 8 turn the photo a quarter: drawn, its sides swap.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// The preview decoded, drawn at `previewSide` pixels on its long side and blurred there
    /// (two box blur passes, close to a Gaussian), so on screen it only stretches: no blur to
    /// draw while the feed scrolls. nil when it isn't an image.
    static func blurredPreview(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: previewSide
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let tiny = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              tiny.width > 0, tiny.height > 0
        else { return nil }
        let longSide = Double(max(tiny.width, tiny.height))
        let width = max(1, Int((Double(tiny.width) * Double(previewSide) / longSide).rounded()))
        let height = max(1, Int((Double(tiny.height) * Double(previewSide) / longSide).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(tiny, in: CGRect(x: 0, y: 0, width: width, height: height))
        let count = width * height * 4
        if context.bytesPerRow == width * 4, let buffer = context.data {
            let bytes = UnsafeMutableBufferPointer(start: buffer.bindMemory(to: UInt8.self, capacity: count), count: count)
            var pixels = Array(bytes)
            for _ in 0..<2 {
                pixels = boxBlur(pixels, width: width, height: height, radius: 2)
            }
            for index in 0..<count {
                bytes[index] = pixels[index]
            }
        }
        guard let blurred = context.makeImage() else { return nil }
        return UIImage(cgImage: blurred)
    }

    /// One box blur pass over RGBA `pixels`, `radius` pixels each way: along each row, then
    /// down each column, each byte the rounded average of its window, the edges repeating
    /// their last pixel. Unchanged without a radius or with the wrong number of bytes.
    static func boxBlur(_ pixels: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, pixels.count == width * height * 4 else { return pixels }
        let window = 2 * radius + 1
        // One direction: `lines` lines of `length` pixels, `offset(line, position)` the
        // pixel's place in the image.
        func pass(_ source: [UInt8], lines: Int, length: Int, offset: (Int, Int) -> Int) -> [UInt8] {
            var result = source
            for line in 0..<lines {
                for position in 0..<length {
                    for channel in 0..<4 {
                        var sum = 0
                        for step in -radius...radius {
                            let neighbour = min(max(position + step, 0), length - 1)
                            sum += Int(source[offset(line, neighbour) * 4 + channel])
                        }
                        result[offset(line, position) * 4 + channel] = UInt8((sum + window / 2) / window)
                    }
                }
            }
            return result
        }
        let rows = pass(pixels, lines: height, length: width) { y, x in y * width + x }
        return pass(rows, lines: width, length: height) { x, y in y * width + x }
    }
}

/// Which posts' photos the feed loads before their rows show (`FeedPhotoLoader.prefetch`).
nonisolated enum FeedPhotoPrefetch {
    /// Posts loaded ahead of the one that just came on screen: about three screens of feed.
    static let ahead = 5
    /// Posts loaded first when the app comes back to the feed: the newest.
    static let top = 5

    /// The `count` posts after the one with `id`, nearest first; none when it isn't there.
    static func posts(after id: String, in items: [PhotoFeedItem],
                      count: Int = FeedPhotoPrefetch.ahead) -> [PhotoPost] {
        guard count > 0, let index = items.firstIndex(where: { $0.id == id }) else { return [] }
        return items[(index + 1)...].prefix(count).map(\.post)
    }

    /// The first `count` posts: the newest.
    static func first(_ items: [PhotoFeedItem], count: Int = FeedPhotoPrefetch.top) -> [PhotoPost] {
        guard count > 0 else { return [] }
        return items.prefix(count).map(\.post)
    }
}

extension SocialServices {
    /// The app's own: photos from `PostedPhotoCache` and `FeedPhotoLoader`, haptics from
    /// `Haptics`, which keeps to the person's haptics switch.
    @MainActor static var live: SocialServices {
        SocialServices(
            cachedPhoto: { source, pixels in
                PostedPhotoCache.shared.image(for: source.postedURL)
                    ?? FeedPhotoLoader.shared.cachedImage(for: source.url, pixels: pixels)
            },
            loadPhoto: { source, pixels in
                try await FeedPhotoLoader.shared.image(for: source.url, pixels: pixels)
            },
            preview: { data, url in FeedPhotoLoader.shared.previewImage(data, for: url) },
            prefetch: { posts, pixels in FeedPhotoLoader.shared.prefetch(posts, pixels: pixels) },
            haptic: { Haptics.shared.play($0) }
        )
    }
}
