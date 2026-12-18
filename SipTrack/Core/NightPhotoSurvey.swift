import Foundation

/// What the night photos folder holds on this phone, read and never changed: each folder,
/// how many photos are in it, and whether a night this app knows owns it. For the
/// "Photos on this phone" page in Help, so that a photo the app cannot find can be told
/// from one that is no longer on the phone.
nonisolated enum NightPhotoSurvey {
    /// One folder under the root, or the root itself when files lie loose in it.
    struct Folder: Equatable, Sendable, Identifiable {
        /// The folder's name (a night's key, `DataStore.nightPhotoFolderName(eventId:)`);
        /// empty for the root.
        let name: String
        let photos: Int
        /// Files that are not photos.
        let otherFiles: Int
        /// When the newest photo in it was taken.
        let newest: Date?
        /// The night whose folder this is, when this app knows one.
        let nightId: String?
        let nightStart: Date?
        let isRoot: Bool

        var id: String { isRoot ? "/" : name }
    }

    struct Result: Equatable, Sendable {
        var rootExists = false
        /// Whether the root is left out of the iCloud backup; nil when there is no root or
        /// the flag can't be read.
        var excludedFromBackup: Bool?
        /// Newest first; folders with no photo last.
        var folders: [Folder] = []

        var photos: Int { folders.reduce(0) { $0 + $1.photos } }
        /// Night folders holding at least one photo (loose files are not a night).
        var nightsWithPhotos: Int { folders.filter { !$0.isRoot && $0.photos > 0 }.count }
        var newest: Date? { folders.compactMap(\.newest).max() }
    }

    static func survey(root: URL, nights: [NightPhotoRecovery.Night]) -> Result {
        var result = Result()
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else { return result }
        result.rootExists = true
        result.excludedFromBackup = (try? root.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup

        let owners = Dictionary(nights.map { (DataStore.nightPhotoFolderName(eventId: $0.id), $0) },
                                uniquingKeysWith: { first, _ in first })
        var loose: [String] = []
        for entry in visible(in: root) {
            let url = root.appendingPathComponent(entry)
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                loose.append(entry)
                continue
            }
            let owner = owners[entry]
            result.folders.append(folder(name: entry, names: visible(in: url), in: url,
                                         nightId: owner?.id, nightStart: owner?.start, isRoot: false))
        }
        if !loose.isEmpty {
            result.folders.append(folder(name: "", names: loose, in: root, nightId: nil, nightStart: nil, isRoot: true))
        }
        result.folders.sort {
            ($0.newest ?? .distantPast, $0.name) > ($1.newest ?? .distantPast, $1.name)
        }
        return result
    }

    private static func folder(name: String, names: [String], in url: URL,
                               nightId: String?, nightStart: Date?, isRoot: Bool) -> Folder {
        let times = names.compactMap { NightPhotoStore.takenAt(name: $0, in: url) }
        return Folder(name: name, photos: times.count, otherFiles: names.count - times.count,
                      newest: times.max(), nightId: nightId, nightStart: nightStart, isRoot: isRoot)
    }

    /// The names in a folder, without the hidden ones (".DS_Store").
    private static func visible(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }
    }
}
