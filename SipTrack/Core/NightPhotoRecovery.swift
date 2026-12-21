import Foundation

/// Finds night photos that sit where their night's listing does not look, and moves
/// them into that night's folder.
///
/// A night lists only its own folder (`DataStore.nightPhotoFolderName(eventId:)`). A photo
/// in a folder that matches no night this app knows (an "orphan" folder), or loose in
/// the root, would never show anywhere. Photos live only on this phone, so instead of
/// staying lost each one goes to the night whose time holds the moment it was taken.
///
/// Nothing is ever deleted that is not already copied: a photo is copied first, the
/// copy is checked, and only then is the original removed. A photo that falls in no
/// night stays exactly where it is.
nonisolated enum NightPhotoRecovery {
    /// A night as the recovery sees it.
    struct Night: Sendable {
        let id: String
        let start: Date
        /// Nil while the night runs.
        let end: Date?
    }

    /// What one pass found and did, for the log.
    struct Report: Codable, Equatable, Sendable {
        /// Folders under the root.
        var folders = 0
        /// Folders of a night this app knows, and the photos in them.
        var knownFolders = 0
        var photosInKnownFolders = 0
        /// Folders of no known night (the root itself counts when photos lie loose in it).
        var orphanFolders = 0
        var orphanPhotos = 0
        /// Photos moved into their night's folder, and from how many folders.
        var adopted = 0
        var adoptedFromFolders = 0
        /// Orphan photos that fall in no night: left where they are.
        var leftInPlace = 0
        /// Moves that did not complete: the original is still where it was.
        var failedMoves = 0
        /// Files in orphan folders that are not photos (left alone).
        var otherFiles = 0
    }

    /// A photo up to this long before its night started still belongs to it (a phone
    /// clock a little off).
    static let graceBefore: TimeInterval = 5 * 60
    /// And this long after it ended (a night ended by the server at its last activity).
    static let graceAfter: TimeInterval = 30 * 60

    /// The night a photo taken at `date` belongs to: one whose start-to-end holds it,
    /// else one whose graces do; the latest to start when several do.
    static func night(for date: Date, in nights: [Night], now: Date) -> Night? {
        func latest(_ list: [Night]) -> Night? { list.max { $0.start < $1.start } }
        let inside = nights.filter { date >= $0.start && date <= ($0.end ?? now) }
        if let found = latest(inside) { return found }
        return latest(nights.filter {
            date >= $0.start.addingTimeInterval(-graceBefore)
                && date <= ($0.end ?? now).addingTimeInterval(graceAfter)
        })
    }

    typealias Copy = (_ source: URL, _ destination: URL) throws -> Void

    static func copyFile(_ source: URL, _ destination: URL) throws {
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// One pass over `root`: every photo in an orphan folder (or loose in the root)
    /// whose time falls in one of `nights` moves into that night's folder.
    static func adopt(root: URL, nights: [Night], now: Date = .now, copy: Copy = NightPhotoRecovery.copyFile) -> Report {
        var report = Report()
        let known = Set(nights.map { DataStore.nightPhotoFolderName(eventId: $0.id) })
        var orphans: [(folder: URL, files: [URL])] = []
        var loose: [URL] = []
        for entry in contents(of: root) ?? [] {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                if NightPhotoStore.takenAt(name: entry.lastPathComponent, in: root) != nil { loose.append(entry) }
                continue
            }
            report.folders += 1
            let files = contents(of: entry) ?? []
            if known.contains(entry.lastPathComponent) {
                report.knownFolders += 1
                report.photosInKnownFolders += files.filter { NightPhotoStore.takenAt(name: $0.lastPathComponent, in: entry) != nil }.count
            } else {
                orphans.append((entry, files))
            }
        }
        if !loose.isEmpty { orphans.append((root, loose)) }

        for (folder, files) in orphans {
            report.orphanFolders += 1
            var movedHere = 0
            for source in files {
                guard let taken = NightPhotoStore.takenAt(name: source.lastPathComponent, in: folder) else {
                    report.otherFiles += 1
                    continue
                }
                report.orphanPhotos += 1
                guard let owner = Self.night(for: taken, in: nights, now: now) else {
                    report.leftInPlace += 1
                    continue
                }
                let target = root.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: owner.id), isDirectory: true)
                if move(source, into: target, takenAt: taken, copy: copy) {
                    report.adopted += 1
                    movedHere += 1
                } else {
                    report.failedMoves += 1
                }
            }
            if movedHere > 0 { report.adoptedFromFolders += 1 }
            // An orphan folder that is empty now goes; one with anything left in it stays.
            if folder != root, movedHere > 0, contents(of: folder)?.isEmpty == true {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        return report
    }

    /// Copies `source` into `folder`, checks the copy, and only then removes `source`.
    /// Returns false, with `source` untouched, when any step fails.
    static func move(_ source: URL, into folder: URL, takenAt: Date, copy: Copy = NightPhotoRecovery.copyFile) -> Bool {
        let files = FileManager.default
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
        // A name that does not start with its time gets the camera's: its time came from
        // the file's date, which the copy does not keep.
        let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension.lowercased()
        let keepsName = NightPhotoStore.timeInName(source.lastPathComponent) != nil
        var destination = folder.appendingPathComponent(
            keepsName ? source.lastPathComponent : NightPhotoStore.fileName(takenAt: takenAt, ext: ext))
        if files.fileExists(atPath: destination.path) {
            // The same photo already there (a pass that stopped between its copy and its
            // delete): the original is a duplicate, and goes.
            if let a = try? Data(contentsOf: source), let b = try? Data(contentsOf: destination), a == b {
                return remove(source)
            }
            destination = folder.appendingPathComponent(NightPhotoStore.fileName(takenAt: takenAt, ext: ext))
        }
        do {
            try copy(source, destination)
        } catch {
            // Only ever a file this call made: the name was free a moment ago.
            try? files.removeItem(at: destination)
            return false
        }
        guard let sourceSize = size(of: source), sourceSize > 0, size(of: destination) == sourceSize else {
            try? files.removeItem(at: destination)
            return false
        }
        return remove(source)
    }

    /// Nil when the folder cannot be read, so that an unreadable folder never looks empty.
    private static func contents(of folder: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
    }

    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
    }

    private static func remove(_ url: URL) -> Bool {
        (try? FileManager.default.removeItem(at: url)) != nil
    }
}

// MARK: - Running it

extension NightPhotoRecovery {
    @MainActor private static var hasRun = false

    /// The last launch's search, kept for Help → "Photos on this phone".
    struct LastSearch: Codable, Equatable, Sendable {
        var at: Date
        /// Nights this app knew when it looked.
        var nights: Int
        /// False when it looked before the account's nights came from the cloud (it gives
        /// up waiting after 60 s): a night not yet here could not take its photos.
        var hadCloudNights: Bool
        var report: Report
    }

    static let lastSearchKey = "nightPhotos.lastSearch"

    static func saveLastSearch(_ search: LastSearch, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(search) else { return }
        defaults.set(data, forKey: lastSearchKey)
    }

    static func lastSearch(in defaults: UserDefaults = .standard) -> LastSearch? {
        guard let data = defaults.data(forKey: lastSearchKey) else { return nil }
        return try? JSONDecoder().decode(LastSearch.self, from: data)
    }

    /// The pass, once a launch, off the main thread. Waits up to a minute for the first
    /// cloud merge, so that the folder of a night not loaded yet is not taken for an orphan.
    @MainActor static func adoptOnce(nights store: NightStore, sharedNight: SharedNightSync) async {
        guard !hasRun else { return }
        hasRun = true
        var waited = 0
        while !sharedNight.hasAppliedCloudData, waited < 60 {
            try? await Task.sleep(for: .seconds(1))
            waited += 1
            if Task.isCancelled {
                hasRun = false
                return
            }
        }
        let nights = store.events.map { Night(id: $0.id, start: $0.startTime, end: $0.endTime) }
        let root = NightPhotoStore.rootFolder
        let report = await Task.detached(priority: .utility) {
            // Up to 1.0.31 the folder was left out of the iCloud backup.
            NightPhotoStore.includeInBackup(root: root)
            return NightPhotoRecovery.adopt(root: root, nights: nights)
        }.value
        saveLastSearch(LastSearch(at: .now, nights: nights.count,
                                  hadCloudNights: sharedNight.hasAppliedCloudData, report: report))
        NSLog("NIGHT_PHOTOS adopted %ld photos from %ld folders; %ld folders, %ld of %ld known nights holding %ld photos; %ld orphan folders with %ld photos, %ld left in place (in no night), %ld moves failed, %ld other files",
              report.adopted, report.adoptedFromFolders, report.folders, report.knownFolders, nights.count,
              report.photosInKnownFolders, report.orphanFolders, report.orphanPhotos, report.leftInPlace,
              report.failedMoves, report.otherFiles)
        if report.adopted > 0 { store.photoRevision += 1 }
    }
}
