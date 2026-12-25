import SwiftUI
import UIKit

/// The photo the recap opens on when a Summary thumbnail was tapped: its image is already
/// in hand, so the zoom lands on it.
struct StoryOpeningPhoto {
    let asset: StoryAsset
    let image: UIImage?
}

/// A night's recap. It reads the night from `NightStore` and its photos from
/// `NightStoryStore` for `MorningRecapContent`. Opened from the Summary, and from the
/// morning notification, where it ends on the check-in.
struct MorningRecapScreen: View {
    let eventId: String
    var openingPhoto: StoryOpeningPhoto? = nil
    /// "How are you feeling?": set only where the recap leads to the morning check-in.
    var checkIn: (() -> Void)? = nil
    /// What closing does; nil goes back.
    var close: (() -> Void)? = nil
    @Environment(NightStore.self) private var nights
    @Environment(NightStoryStore.self) private var stories
    @Environment(DrinkCatalogStore.self) private var catalog
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var model: MorningRecapContent.Model?
    @State private var loaded = false
    /// On its way back: the tab bar comes in with the page under the recap, not after it.
    @State private var closing = false
    @State private var sharing: RecapVideoRequest?
    /// What the video does with each photo's small one, as edited on the recap.
    @State private var edits: [String: RecapShotEdit] = [:]

    var body: some View {
        Group {
            if let model {
                MorningRecapContent(model: model,
                                    actions: .init(close: done, checkIn: { checkIn?() },
                                                   share: { sharing = RecapVideoRequest(model: model, edits: edits) }),
                                    openingPhotoId: openingPhoto?.asset.id, openingImage: openingPhoto?.image,
                                    loadPhoto: NightPhotoStore.thumbnail(for:size:),
                                    edits: $edits, loadParts: { await stories.parts(of: $0) })
            } else if loaded {
                DSEmptyState(systemImage: "moon.zzz", title: String(localized: "This night is no longer here")) {
                    Button("Close", action: done)
                        .buttonStyle(.dsPrimary)
                }
            } else {
                DSColor.background.ignoresSafeArea()
            }
        }
        .sharesRecapVideo($sharing)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        // Full screen, like the night screen: no tab bar over the recap.
        .hidesAppTabBar(active: close == nil && !closing && router.selectedTab == .home)
        .task(id: eventId) {
            if let event = nights.events.first(where: { $0.id == eventId }) {
                model = MorningRecapContent.Model(review: nights.nightReview(for: event),
                                                  photos: stories.recapPhotos(of: eventId),
                                                  drinkTypes: catalog.allDrinkTypes, offersCheckIn: checkIn != nil)
            }
            loaded = true
        }
    }

    private func done() {
        closing = true
        if let close { close() } else { dismiss() }
    }
}
