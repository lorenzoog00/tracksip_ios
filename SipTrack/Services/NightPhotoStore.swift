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

    /// A photo's file as it is on the phone, read off the main actor; nil when it is gone.
    static func exportData(for id: String) async -> Data? {
        guard let url = fileURL(for: id) else { return nil }
        return await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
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

    /// Scaled down (never up) so the long edge is at most `maxSide` pixels. Posts use it too (`PostJPEG`).
    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > maxSide else { return image }
        let factor = maxSide / longest
        let size = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
