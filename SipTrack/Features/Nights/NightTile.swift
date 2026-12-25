import SwiftUI

/// One past night in the carousel, read from the nights for `NightCard`. Photos: the night's
/// photos, one every 3 seconds, and a tap plays the slideshow; a night with none shows its
/// drinks and opens the night. Stats: a short summary, and a tap opens the night.
struct NightTile: View {
    @Environment(NightStore.self) private var nights
    @Environment(ProfileStore.self) private var profile
    let event: NightEvent
    let mode: NightCardMode
    let size: CGSize
    /// False while another tab covers Nights, so the photos hold still.
    let isOnScreen: Bool

    /// Taken on this phone with the app's camera; nights from elsewhere have none here.
    @State private var photos: [StoryAsset] = []
    /// The photo on show.
    @State private var photoIndex = 0

    private var showsPhotos: Bool { mode == .photos && !photos.isEmpty }

    var body: some View {
        NavigationLink(value: showsPhotos ? Route.stories(event.id) : Route.summary(event.id)) {
            NightCard(date: AppDates.formatter("EEE d MMM").string(from: event.startTime),
                      name: event.displayName, face: face, size: size, curve: curve) {
                if showsPhotos {
                    NightPhotoReel(photos: photos, size: size, isPlaying: isOnScreen, index: $photoIndex)
                }
            }
        }
        .buttonStyle(DSPlainButtonStyle())
        // Listed as the card appears, so a night with photos never starts on its drinks.
        .onChange(of: nights.photoRevision, initial: true) {
            photos = NightPhotoStore.assets(eventId: event.id)
        }
    }

    private var face: NightCardFace {
        if showsPhotos { return .photos(count: photos.count, showing: photoIndex) }
        if mode == .stats { return .stats(stats) }
        return .drinks(nights.totalDrinks(for: event.id))
    }

    /// Worked out only for the face that draws it.
    private var curve: BACPath? {
        if case .drinks = face { nights.curve(for: event) } else { nil }
    }

    private var stats: [NightCardStat] {
        let drinks = nights.totalDrinks(for: event.id)
        let peak = nights.peakBAC(for: event)
        var lines = [
            NightCardStat(value: "\(drinks)", label: drinks == 1 ? String(localized: "drink") : String(localized: "drinks")),
            NightCardStat(value: peak > 0 ? BACFormat.text(peak) : "–", label: String(localized: "peak BAC"),
                         level: peak > 0 ? peak : nil),
        ]
        if profile.showsCalories {
            let calories = Int(nights.totalCalories(for: event.id).rounded())
            lines.append(NightCardStat(value: calories.formatted(), label: "cal"))
        }
        lines.append(NightCardStat(value: FriendNightFormat.duration(event.duration), label: String(localized: "out")))
        return lines
    }
}

/// A night's photos one after another, `NightPhotoReelWait.interval` each, back to the first
/// after the last. Only the photo on show and the ones on either side of it are in memory.
private struct NightPhotoReel: View {
    let photos: [StoryAsset]
    let size: CGSize
    let isPlaying: Bool
    /// The photo on show; the card draws which one it is.
    @Binding var index: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    /// The photo before it, whole underneath while `image` fades in over it: with both half
    /// there, the card would darken at every turn.
    @State private var previous: UIImage?

    /// How long one photo takes to give way to the next.
    private static let turn = Animation.easeInOut(duration: 0.6)

    private struct Reel: Equatable {
        let ids: [String]
        let isPlaying: Bool
    }

    var body: some View {
        ZStack {
            if let previous { picture(previous) }
            if let image {
                picture(image)
                    .id(index)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: Reel(ids: photos.map(\.id), isPlaying: isPlaying)) { await play() }
        .accessibilityHidden(true)
    }

    private func picture(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func play() async {
        guard !photos.isEmpty else {
            image = nil
            return
        }
        if image == nil || index >= photos.count {
            let first = await thumbnail(photos[0])
            guard !Task.isCancelled else { return }
            withAnimation(DSMotion.fade) {
                index = 0
                image = first
            }
        }
        guard isPlaying, photos.count > 1 else { return }
        while !Task.isCancelled {
            let nextIndex = (index + 1) % photos.count
            // Loaded while the current one is on show.
            async let next = thumbnail(photos[nextIndex])
            await NightPhotoReelWait.next()
            let nextImage = await next
            guard !Task.isCancelled else { return }
            previous = image ?? previous
            withAnimation(reduceMotion ? DSMotion.fade : Self.turn) {
                index = nextIndex
                image = nextImage
            }
        }
    }

    private func thumbnail(_ photo: StoryAsset) async -> UIImage? {
        for await image in NightPhotoStore.thumbnail(for: photo.id, size: size) {
            return image
        }
        return nil
    }
}
