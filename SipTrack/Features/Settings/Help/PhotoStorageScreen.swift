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
        SettingsScrollPage(String(localized: "Photos on this phone")) {
            SettingsSection(String(localized: "On this phone"), content: {
                lines(PhotoStorageCopy.overview(survey))
            }, footer: {
                SettingsFooterText(text: PhotoStorageCopy.footer, error: nil)
            })
            if !survey.folders.isEmpty {
                SettingsSection(String(localized: "Folders")) {
                    ForEach(survey.folders) { folder in
                        SettingsRowLabel(PhotoStorageCopy.folderTitle(folder),
                                         subtitle: PhotoStorageCopy.folderDetail(folder), accessory: .none)
                    }
                }
            }
            SettingsSection(String(localized: "Last photo search")) {
                lines(PhotoStorageCopy.searchLines(search))
            }
            SettingsSection {
                SettingsActionRow(title: String(localized: "Copy report")) {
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

    static let footer = [String(localized: "Night photos are kept only on this phone."),
        String(localized: "A folder of no known night holds photos no night lists.")].joined(separator: " ")

    /// Under the Help row: "14 photos in 3 nights · last 12 Dec 2026".
    static func rowSubtitle(_ survey: NightPhotoSurvey.Result?) -> String {
        guard let survey else { return String(localized: "Checking…") }
        guard survey.photos > 0 else { return String(localized: "No photos") }
        var text = String(localized: "\(count(survey.photos, String(localized: "photo"))) in \(count(survey.nightsWithPhotos, String(localized: "night")))")
        if let newest = survey.newest { text += " · " + String(localized: "last \(day.string(from: newest))") }
        return text
    }

    static func overview(_ survey: NightPhotoSurvey.Result) -> [Line] {
        let backup: String
        switch survey.excludedFromBackup {
        case .some(true): backup = String(localized: "No")
        case .some(false): backup = String(localized: "Yes")
        case .none: backup = survey.rootExists ? String(localized: "Unknown") : String(localized: "No folder")
        }
        return [
            Line(title: String(localized: "Photos"), value: "\(survey.photos)"),
            Line(title: String(localized: "Nights with photos"), value: "\(survey.nightsWithPhotos)"),
            Line(title: String(localized: "Folders of no known night"), value: "\(survey.folders.filter { $0.nightId == nil }.count)"),
            Line(title: String(localized: "Last photo"), value: survey.newest.map { moment.string(from: $0) } ?? String(localized: "None")),
            Line(title: String(localized: "In iCloud backup"), value: backup),
        ]
    }

    /// The night's date, or what the folder is when no night owns it.
    static func folderTitle(_ folder: NightPhotoSurvey.Folder) -> String {
        if folder.isRoot { return String(localized: "Loose in the photos folder") }
        guard folder.nightId != nil else { return String(localized: "No known night") }
        return folder.nightStart.map { night.string(from: $0) } ?? String(localized: "Known night")
    }

    /// "6 photos · last 12 Dec, 23:10 · 0123456789abcdef0123456789abcdef".
    static func folderDetail(_ folder: NightPhotoSurvey.Folder) -> String {
        var parts = [count(folder.photos, String(localized: "photo"))]
        if folder.otherFiles > 0 { parts.append(count(folder.otherFiles, String(localized: "other file"))) }
        if let newest = folder.newest { parts.append(String(localized: "last \(moment.string(from: newest))")) }
        if !folder.isRoot { parts.append(folder.name) }
        return parts.joined(separator: " · ")
    }

    static func searchLines(_ search: NightPhotoRecovery.LastSearch?) -> [Line] {
        guard let search else { return [Line(title: String(localized: "Not run yet"), value: "")] }
        let report = search.report
        return [
            Line(title: String(localized: "Ran"), value: moment.string(from: search.at)),
            Line(title: String(localized: "Nights known"), value: "\(search.nights)"),
            Line(title: String(localized: "Nights loaded from the cloud"), value: search.hadCloudNights ? String(localized: "Yes") : String(localized: "Not yet")),
            Line(title: String(localized: "Photos in their night's folder"), value: "\(report.photosInKnownFolders)"),
            Line(title: String(localized: "Photos found elsewhere"), value: "\(report.orphanPhotos)"),
            Line(title: String(localized: "Moved to their night"), value: "\(report.adopted)"),
            Line(title: String(localized: "Left: taken in no night"), value: "\(report.leftInPlace)"),
            Line(title: String(localized: "Moves that failed"), value: "\(report.failedMoves)"),
        ]
    }

    /// Everything on the page as plain text, to paste into a message.
    static func report(survey: NightPhotoSurvey.Result, search: NightPhotoRecovery.LastSearch?,
                       version: String) -> String {
        var text = [String(localized: "Photos on this phone (\(version))")]
        text += overview(survey).map { "\($0.title): \($0.value)" }
        text.append(String(localized: "Folders:"))
        text += survey.folders.isEmpty ? [String(localized: "none")] : survey.folders.map { "- \(folderTitle($0)): \(folderDetail($0))" }
        text.append(String(localized: "Last photo search:"))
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
