import Foundation
import Testing
import UIKit
@testable import siptrack

/// A night's photos exist on the phone only. A sign-out keeps them, for the account
/// that signs in again; deleting the account, or the night, removes them.
@MainActor
struct NightMediaWipeTests {

    private func temporaryStore() throws -> (DataStore, URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NightMediaWipeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (DataStore(directory: folder), folder)
    }

    private func night(in store: DataStore) -> NightEvent {
        store.createEvent(name: nil, drivingMode: false, bacLimit: nil, userId: "uid-1")
    }

    /// A file where the camera puts a night's photo.
    private func addPhoto(to store: DataStore, eventId: String) throws -> URL {
        let folder = store.nightPhotoFolder(eventId: eventId)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photo = folder.appendingPathComponent("1700000000000-abcd1234.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: photo)
        return photo
    }

    private func addStoryVideo(to store: DataStore, eventId: String, from folder: URL) throws -> URL {
        let rendered = folder.appendingPathComponent("render-\(UUID().uuidString).mp4")
        try Data([0, 1, 2]).write(to: rendered)
        return try store.saveNightStoryVideo(from: rendered, eventId: eventId)
    }

    private func addStory(to store: DataStore, eventId: String, leavingOut assetId: String) {
        var state = NightStoryState()
        state.setCaption("Best round", for: "peak")
        state.excludedAssetIds.insert(assetId)
        state.videoKey = "reel-1 made"
        store.saveNightStoryState(state, eventId: eventId)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test func aSignOutKeepsANightsPhotosAndItsStory() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let event = night(in: store)
        let photo = try addPhoto(to: store, eventId: event.id)
        addStory(to: store, eventId: event.id, leavingOut: "left-out")
        let video = try addStoryVideo(to: store, eventId: event.id, from: folder)
        #expect(exists(video))

        store.clearForSignOut()

        // The account's data is gone from the phone...
        #expect(store.loadEvents().isEmpty)
        // ...the photos, which are nowhere else, are not.
        #expect(exists(photo))
        let story = store.loadNightStoryState(eventId: event.id)
        #expect(story.captions["peak"] == "Best round")
        #expect(story.excludedAssetIds == ["left-out"])
        #expect(story.videoKey == "reel-1 made")
        // The video is made again from the photos.
        #expect(!exists(video))
        #expect(store.savedNightStoryVideo(eventId: event.id) == nil)
    }

    @Test func deletingTheAccountRemovesEveryNightsPhotos() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = night(in: store)
        let second = night(in: store)
        let firstPhoto = try addPhoto(to: store, eventId: first.id)
        let secondPhoto = try addPhoto(to: store, eventId: second.id)
        addStory(to: store, eventId: first.id, leavingOut: "left-out")
        let video = try addStoryVideo(to: store, eventId: first.id, from: folder)

        // The order of `FirebaseManager.deleteAccount`: the media, then the sign-out.
        store.deleteNightMedia()
        store.clearForSignOut()

        #expect(!exists(firstPhoto))
        #expect(!exists(secondPhoto))
        #expect(!exists(store.nightPhotoFolder(eventId: first.id)))
        #expect(!exists(store.nightPhotoFolder(eventId: second.id)))
        #expect(!exists(video))
        let story = store.loadNightStoryState(eventId: first.id)
        #expect(story.captions.isEmpty)
        #expect(story.excludedAssetIds.isEmpty)
        #expect(store.loadEvents().isEmpty)
    }

    @Test func deletingANightRemovesItsPhotosAndNoOtherNights() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let deleted = night(in: store)
        let kept = night(in: store)
        let deletedPhoto = try addPhoto(to: store, eventId: deleted.id)
        let keptPhoto = try addPhoto(to: store, eventId: kept.id)
        addStory(to: store, eventId: deleted.id, leavingOut: "left-out")
        addStory(to: store, eventId: kept.id, leavingOut: "left-out")
        let deletedVideo = try addStoryVideo(to: store, eventId: deleted.id, from: folder)
        let keptVideo = try addStoryVideo(to: store, eventId: kept.id, from: folder)

        store.deleteEvent(deleted.id)

        #expect(!exists(deletedPhoto))
        #expect(!exists(store.nightPhotoFolder(eventId: deleted.id)))
        #expect(!exists(deletedVideo))
        #expect(store.loadNightStoryState(eventId: deleted.id).captions.isEmpty)
        #expect(exists(keptPhoto))
        #expect(exists(keptVideo))
        #expect(store.loadNightStoryState(eventId: kept.id).captions["peak"] == "Best round")
        #expect(store.loadEvents().map(\.id) == [kept.id])
    }

    /// The two deletes above work on the folder `DataStore` computes. It has to be the
    /// one the camera saves into, which `NightPhotoStore` computes on its own.
    @Test func theAppsStoreDeletesTheFolderTheCameraSavesInto() throws {
        let eventId = "wipe-test-\(UUID().uuidString)"
        defer { NightPhotoStore.deleteAll(eventId: eventId) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        try #require(NightPhotoStore.save(image, eventId: eventId) != nil)

        let folder = DataStore.shared.nightPhotoFolder(eventId: eventId)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 1)
        #expect(names.allSatisfy { $0.hasSuffix(".jpg") })
    }
}
