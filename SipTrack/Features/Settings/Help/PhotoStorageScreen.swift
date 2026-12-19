import SwiftUI

// MARK: - Photos on this phone

/// Help → "Photos on this phone": every night photo folder on this phone, how many photos
/// each holds and whether a night owns it, and what the last launch's search for photos
/// outside their night's folder found. Read only. Night photos are kept only on the phone,
/// so this tells a photo the app can't find from one that is no longer there.
struct PhotoStorageScreen: View {
    let survey: NightPhotoSurvey.Result
    let search: NightPhotoRecovery.LastSearch?
    @Environment(SettingsEnvironment.self) private var settings

    var body: some View {
        SettingsScrollPage("Photos on this phone") {
            SettingsSection("On this phone", content: {
                lines(PhotoStorageCopy.overview(survey))
            }, footer: {
                SettingsFooterText(PhotoStorageCopy.footer, error: nil)
            })
            if !survey.folders.isEmpty {
                SettingsSection("Folders") {
                    ForEach(survey.folders) { folder in
                        SettingsRowLabel(PhotoStorageCopy.folderTitle(folder),
                                         subtitle: PhotoStorageCopy.folderDetail(folder), accessory: .none)
                    }
                }
            }
            SettingsSection("Last photo search") {
                lines(PhotoStorageCopy.searchLines(search))
            }
            SettingsSection {
                SettingsActionRow("Copy report") {
                    settings.copy(PhotoStorageCopy.report(survey: survey, search: search, version: AppVersion.current))
                }
            }
        }
    }

    private func lines(_ lines: [PhotoStorageCopy.Line]) -> some View {
        ForEach(lines) { line in
            SettingsRowLabel(line.title, value: line.value, accessory: .none)
        }
    }
}

/// The words of "Photos on this phone", kept out of the view so the tests can reach them.
enum PhotoStorageCopy {
    struct Line: Identifiable, Equatable {
        let title: String
        let value: String
        var id: String { title }
    }

    static let footer = "Night photos are kept only on this phone. A folder of no known night "
        + "holds photos no night lists."

    /// Under the Help row: "14 photos in 3 nights · last 12 Dec 2026".
    static func rowSubtitle(_ survey: NightPhotoSurvey.Result?) -> String {
        guard let survey else { return "Checking…" }
        guard survey.photos > 0 else { return "No photos" }
        var text = "\(count(survey.photos, "photo")) in \(count(survey.nightsWithPhotos, "night"))"
        if let newest = survey.newest { text += " · last \(day.string(from: newest))" }
        return text
    }

    static func overview(_ survey: NightPhotoSurvey.Result) -> [Line] {
        let backup: String
        switch survey.excludedFromBackup {
        case .some(true): backup = "No"
        case .some(false): backup = "Yes"
        case .none: backup = survey.rootExists ? "Unknown" : "No folder"
        }
        return [
            Line(title: "Photos", value: "\(survey.photos)"),
            Line(title: "Nights with photos", value: "\(survey.nightsWithPhotos)"),
            Line(title: "Folders of no known night", value: "\(survey.folders.filter { $0.nightId == nil }.count)"),
            Line(title: "Last photo", value: survey.newest.map { moment.string(from: $0) } ?? "None"),
            Line(title: "In iCloud backup", value: backup),
        ]
    }

    /// The night's date, or what the folder is when no night owns it.
    static func folderTitle(_ folder: NightPhotoSurvey.Folder) -> String {
        if folder.isRoot { return "Loose in the photos folder" }
        guard folder.nightId != nil else { return "No known night" }
        return folder.nightStart.map { night.string(from: $0) } ?? "Known night"
    }

    /// "6 photos · last 12 Dec, 23:10 · 0123456789abcdef0123456789abcdef".
    static func folderDetail(_ folder: NightPhotoSurvey.Folder) -> String {
        var parts = [count(folder.photos, "photo")]
        if folder.otherFiles > 0 { parts.append(count(folder.otherFiles, "other file")) }
        if let newest = folder.newest { parts.append("last \(moment.string(from: newest))") }
        if !folder.isRoot { parts.append(folder.name) }
        return parts.joined(separator: " · ")
    }

    static func searchLines(_ search: NightPhotoRecovery.LastSearch?) -> [Line] {
        guard let search else { return [Line(title: "Not run yet", value: "")] }
        let report = search.report
        return [
            Line(title: "Ran", value: moment.string(from: search.at)),
            Line(title: "Nights known", value: "\(search.nights)"),
            Line(title: "Nights loaded from the cloud", value: search.hadCloudNights ? "Yes" : "Not yet"),
            Line(title: "Photos in their night's folder", value: "\(report.photosInKnownFolders)"),
            Line(title: "Photos found elsewhere", value: "\(report.orphanPhotos)"),
            Line(title: "Moved to their night", value: "\(report.adopted)"),
            Line(title: "Left: taken in no night", value: "\(report.leftInPlace)"),
            Line(title: "Moves that failed", value: "\(report.failedMoves)"),
        ]
    }

    /// Everything on the page as plain text, to paste into a message.
    static func report(survey: NightPhotoSurvey.Result, search: NightPhotoRecovery.LastSearch?,
                       version: String) -> String {
        var text = ["Photos on this phone (\(version))"]
        text += overview(survey).map { "\($0.title): \($0.value)" }
        text.append("Folders:")
        text += survey.folders.isEmpty ? ["none"] : survey.folders.map { "- \(folderTitle($0)): \(folderDetail($0))" }
        text.append("Last photo search:")
        text += searchLines(search).map { $0.value.isEmpty ? $0.title : "\($0.title): \($0.value)" }
        return text.joined(separator: "\n")
    }

    private static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }

    private static let day = AppDates.formatter("d MMM yyyy")
    private static let night = AppDates.formatter("EEE d MMM yyyy")
    private static let moment = AppDates.formatter("d MMM yyyy, HH:mm")
}
