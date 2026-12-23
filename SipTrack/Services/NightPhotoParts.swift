import UIKit

/// A shot's big and small photos apart, for the recap video's editor. Kept on the phone for
/// shots taken since the camera saves them (`NightPhotoStore.saveParts`); for an older shot
/// that was posted, read back once from its post while its night is still up, and kept.
/// nil for a shot with one camera, or an older one never posted.
enum NightPhotoParts {
    @MainActor
    static func load(_ assetId: String) async -> (main: UIImage, inset: UIImage)? {
        if let kept = await NightPhotoStore.parts(for: assetId) { return kept }
        guard let link = PhotoPostCenter.shared.link(forPhoto: assetId),
              let uid = FirebaseManager.shared.currentUserId(),
              let post = try? await FirebasePhotoService().photo(owner: uid, startedAt: link.startedAt,
                                                               photoId: link.photoId),
              let insetURL = post.insetURL,
              let main = await download(post.mainURL), let inset = await download(insetURL)
        else { return nil }
        NightPhotoStore.saveParts(main: main, inset: inset, for: assetId)
        return await NightPhotoStore.parts(for: assetId)
    }

    private static func download(_ url: URL) async -> Data? {
        guard let answer = try? await URLSession.shared.data(from: url),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200, UIImage(data: answer.0) != nil else { return nil }
        return answer.0
    }
}
