import Foundation
@testable import siptrack

extension NightPhotoStore {
    /// Tests' clean-up. The app deletes a night's folder through `DataStore`.
    static func deleteAll(eventId: String) {
        try? FileManager.default.removeItem(at: rootFolder.appendingPathComponent(DataStore.nightPhotoFolderName(eventId: eventId)))
    }
}
