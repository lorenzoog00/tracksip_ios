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

    /// A story video as the versions before the morning recap left it.
    private func addOldStoryVideo(to store: DataStore) throws -> URL {
        let folder = store.oldStoryVideoFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data([0, 1, 2]).write(to: video)
        return video
    }

    /// The nights' story state as the versions before the morning recap wrote it, with a
    /// caption and the photo left out of each story.
    private func addOldStories(in folder: URL, leavingOut assetId: String, of eventIds: [String]) throws {
        let stories = eventIds.map {
            "\"\($0)\":{\"generatedAt\":\"2026-11-01T02:00:00Z\",\"captions\":{\"peak\":\"Best round\"},\"excludedAssetIds\":[\"\(assetId)\"]}"
        }
        try Data("{\(stories.joined(separator: ","))}".utf8)
            .write(to: folder.appendingPathComponent("siptrack_night_stories.json"))
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test func aSignOutKeepsANightsPhotosAndItsStory() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let event = night(in: store)
        let photo = try addPhoto(to: store, eventId: event.id)
        try addOldStories(in: folder, leavingOut: "left-out", of: [event.id])
        #expect(store.loadNightStoryState(eventId: event.id).excludedAssetIds == ["left-out"])

        store.clearForSignOut()

        // The account's data is gone from the phone...
        #expect(store.loadEvents().isEmpty)
        // ...the photos, which are nowhere else, are not, and the one left out of the
        // story stays out of its recap.
        #expect(exists(photo))
        #expect(store.loadNightStoryState(eventId: event.id).excludedAssetIds == ["left-out"])
    }

    @Test func deletingTheAccountRemovesEveryNightsPhotos() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = night(in: store)
        let second = night(in: store)
        let firstPhoto = try addPhoto(to: store, eventId: first.id)
        let secondPhoto = try addPhoto(to: store, eventId: second.id)
        try addOldStories(in: folder, leavingOut: "left-out", of: [first.id])
        let video = try addOldStoryVideo(to: store)

        // The order of `FirebaseManager.deleteAccount`: the media, then the sign-out.
        store.deleteNightMedia()
        store.clearForSignOut()

        #expect(!exists(firstPhoto))
        #expect(!exists(secondPhoto))
        #expect(!exists(store.nightPhotoFolder(eventId: first.id)))
        #expect(!exists(store.nightPhotoFolder(eventId: second.id)))
        #expect(!exists(video))
        #expect(!exists(folder.appendingPathComponent("siptrack_night_stories.json")))
        #expect(store.loadNightStoryState(eventId: first.id).excludedAssetIds.isEmpty)
        #expect(store.loadEvents().isEmpty)
    }

    @Test func deletingANightRemovesItsPhotosAndNoOtherNights() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let deleted = night(in: store)
        let kept = night(in: store)
        let deletedPhoto = try addPhoto(to: store, eventId: deleted.id)
        let keptPhoto = try addPhoto(to: store, eventId: kept.id)
        try addOldStories(in: folder, leavingOut: "left-out", of: [deleted.id, kept.id])

        store.deleteEvent(deleted.id)

        #expect(!exists(deletedPhoto))
        #expect(!exists(store.nightPhotoFolder(eventId: deleted.id)))
        #expect(store.loadNightStoryState(eventId: deleted.id).excludedAssetIds.isEmpty)
        #expect(exists(keptPhoto))
        #expect(store.loadNightStoryState(eventId: kept.id).excludedAssetIds == ["left-out"])
        #expect(store.loadEvents().map(\.id) == [kept.id])
    }

    /// The launch removes the old story videos, and only them, every time it runs.
    @Test func theLaunchRemovesTheOldStoryVideosAndKeepsThePhotos() throws {
        let (store, folder) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        let event = night(in: store)
        let photo = try addPhoto(to: store, eventId: event.id)
        try addOldStories(in: folder, leavingOut: "left-out", of: [event.id])
        let video = try addOldStoryVideo(to: store)

        store.removeOldStoryVideos()
        store.removeOldStoryVideos()

        #expect(!exists(video))
        #expect(!exists(store.oldStoryVideoFolder))
        #expect(exists(photo))
        #expect(store.loadNightStoryState(eventId: event.id).excludedAssetIds == ["left-out"])
        #expect(store.loadEvents().map(\.id) == [event.id])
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
