import UIKit

/// Photos taken with the in-app camera during a night. They live only on this
/// device, in Application Support, one folder per night, and are never read from
/// or written to the user's photo library. The file name carries the moment the
/// photo was taken (milliseconds since 1970), which is what places it on the
/// night's BAC timeline.
nonisolated enum NightPhotoStore {
    /// The longest side a saved photo keeps.
    static let maxSide: CGFloat = 2160

    static func assets(eventId: String) -> [StoryAsset] {
        assets(eventId: eventId, root: rootFolder)
    }

    /// The night's photos under `root` (a test's own folder, or `rootFolder`).
    static func assets(eventId: String, root: URL) -> [StoryAsset] {
        let name = DataStore.nightPhotoFolderName(eventId: eventId)
        let folder = root.appendingPathComponent(name, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.compactMap { file -> StoryAsset? in
            guard let taken = takenAt(name: file, in: folder) else { return nil }
            return StoryAsset(id: "\(name)/\(file)", timestamp: taken, isVideo: false)
        }
        .sorted { $0.timestamp < $1.timestamp }
    }

    static func hasMedia(eventId: String) -> Bool { !assets(eventId: eventId).isEmpty }

    /// The extensions a night photo may have. The camera writes `.jpg`; the others
    /// are listed too, so that no photo on this phone is ever left out for its name.
    private static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png"]

    /// The camera's name for a photo taken at `date`: `<millis since 1970>-<8 chars>.<ext>`.
    static func fileName(takenAt date: Date, ext: String = "jpg") -> String {
        "\(Int64(date.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8)).\(ext)"
    }

    /// The time a file's name starts with (`fileName(takenAt:)`), or nil when it starts
    /// with none. A number too small for milliseconds is read as seconds.
    static func timeInName(_ name: String) -> Date? {
        let stem = (name as NSString).deletingPathExtension
        guard let first = stem.split(separator: "-").first, let number = Double(first),
              number.isFinite, number > 0 else { return nil }
        return Date(timeIntervalSince1970: number >= 100_000_000_000 ? number / 1000 : number)
    }

    /// When the photo in the file `name` was taken, or nil when it is not a photo: the
    /// time in its name, else the file's own creation date.
    static func takenAt(name: String, in folder: URL) -> Date? {
        guard !name.hasPrefix("."), photoExtensions.contains((name as NSString).pathExtension.lowercased()) else {
            return nil
        }
        if let time = timeInName(name) { return time }
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
        return (attributes?[.creationDate] ?? attributes?[.modificationDate]) as? Date
    }

    /// Saves a photo just taken for this night. Returns the new asset, or nil if
    /// the file could not be written.
    @discardableResult
    static func save(_ image: UIImage, eventId: String, takenAt date: Date = .now) -> StoryAsset? {
        let folderName = DataStore.nightPhotoFolderName(eventId: eventId)
        let folder = rootFolder.appendingPathComponent(folderName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = fileName(takenAt: date)
            guard let data = resized(image, maxSide: maxSide).jpegData(compressionQuality: 0.85) else { return nil }
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
            return StoryAsset(id: "\(folderName)/\(name)", timestamp: date, isVideo: false)
        } catch {
            NSLog("Could not save night photo: %@", error.localizedDescription)
            return nil
        }
    }

    static func delete(id: String) {
        guard let url = fileURL(for: id) else { return }
        try? FileManager.default.removeItem(at: url)
        for part in [partURL(id, "main"), partURL(id, "inset")] { if let part { try? FileManager.default.removeItem(at: part) } }
    }

    // MARK: - The two photos of a shot

    /// Keeps a shot's big and small photos apart, beside the photo that has both, so the
    /// recap's video can move the small one or leave it out: `<night>/Parts/<photo>.main.jpg`.
    /// A folder has no photo's extension, so `assets` never lists one.
    /// Nothing when the photo is gone: a night deleted during a download stays deleted.
    static func saveParts(main: Data, inset: Data, for id: String) {
        guard let photo = fileURL(for: id), FileManager.default.fileExists(atPath: photo.path),
              let mainURL = partURL(id, "main"), let insetURL = partURL(id, "inset") else { return }
        try? FileManager.default.createDirectory(at: mainURL.deletingLastPathComponent(), withIntermediateDirectories: false)
        try? main.write(to: mainURL, options: [.atomic, .completeFileProtection])
        try? inset.write(to: insetURL, options: [.atomic, .completeFileProtection])
    }

    /// The big and small photos of a shot, when this phone keeps them apart: no larger than
    /// the video's page, so twelve of them fit in memory.
    static func parts(for id: String) async -> (main: UIImage, inset: UIImage)? {
        guard let mainURL = partURL(id, "main"), let insetURL = partURL(id, "inset") else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let main = UIImage(contentsOfFile: mainURL.path), let inset = UIImage(contentsOfFile: insetURL.path)
            else { return nil }
            let page = CGSize(width: ReelPlan.canvas.width * ReelPlan.scale, height: ReelPlan.canvas.height * ReelPlan.scale)
            let small = CGSize(width: page.width / 2, height: page.height / 2)
            return (main.preparingThumbnail(of: aspectFill(main.size, into: page)) ?? main,
                    inset.preparingThumbnail(of: aspectFill(inset.size, into: small)) ?? inset)
        }.value
    }

    /// The two JPEGs kept for a shot: the big one no larger than the night's photo.
    static func partJPEGs(main: UIImage, inset: UIImage?) -> (main: Data, inset: Data)? {
        guard let inset, let main = resized(main, maxSide: maxSide).jpegData(compressionQuality: 0.85),
              let small = resized(inset, maxSide: maxSide / 2).jpegData(compressionQuality: 0.85) else { return nil }
        return (main, small)
    }

    private static func partURL(_ id: String, _ part: String) -> URL? {
        guard let photo = fileURL(for: id) else { return nil }
        let name = (photo.lastPathComponent as NSString).deletingPathExtension
        return photo.deletingLastPathComponent().appendingPathComponent("Parts", isDirectory: true)
            .appendingPathComponent("\(name).\(part).jpg")
    }

    /// Tests' clean-up. The app deletes a night's folder through `DataStore`.
    static func deleteAll(eventId: String) {
        try? FileManager.default.removeItem(at: rootFolder.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: eventId)))
    }

    static func thumbnail(for id: String, size: CGSize) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                if let url = fileURL(for: id), let image = UIImage(contentsOfFile: url.path) {
                    let target = CGSize(width: size.width * 3, height: size.height * 3)
                    let thumb = image.preparingThumbnail(of: aspectFill(image.size, into: target)) ?? image
                    continuation.yield(thumb)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func exportImage(for id: String) async -> UIImage? {
        guard let url = fileURL(for: id) else { return nil }
        return await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
    }

    // MARK: - Files

    /// Puts the folder back in the iCloud backup: up to 1.0.31 it was left out, so photos
    /// were lost with a new or restored phone. Photos the person took are their own data,
    /// which Apple's guidance says goes in the backup. Nothing happens without a folder.
    static func includeInBackup(root: URL) {
        var root = root
        guard (try? root.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try? root.setResourceValues(values)
    }

    /// Application Support/Night Photos (`DataStore.nightPhotosRoot(in:)`).
    static var rootFolder: URL {
        DataStore.nightPhotosRoot(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    private static func fileURL(for id: String) -> URL? {
        let parts = id.split(separator: "/")
        guard parts.count == 2, !parts.contains(where: { $0 == ".." }) else { return nil }
        return rootFolder.appendingPathComponent(String(parts[0]), isDirectory: true)
            .appendingPathComponent(String(parts[1]))
    }

    private static func aspectFill(_ size: CGSize, into target: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return target }
        // Never above the saved size: upscaling here only cost memory (a landscape
        // photo filled to a phone screen came out over 3000 px wide) and no detail.
        let scale = min(1, max(target.width / size.width, target.height / size.height))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
