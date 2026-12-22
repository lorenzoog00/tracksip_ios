import SwiftUI
import AVKit
import UIKit

struct StoryOpeningPhoto {
    let asset: StoryAsset
    let image: UIImage?
}

/// A night's story: a card per moment, the night's photos with the BAC at each, then the
/// night in numbers. Tapped through like a story; it can be captioned, its photos chosen,
/// and made into a video (`ReelScreen`).
struct StoryScreen: View {
    let eventId: String
    let openingPhoto: StoryOpeningPhoto?
    @Environment(NightStore.self) private var nights
    @Environment(NightStoryStore.self) private var stories
    @Environment(\.playHaptic) private var playHaptic
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var review: NightReview?
    @State private var assets: [StoryAsset] = []
    @State private var state = NightStoryState()
    @State private var momentId: String
    @State private var editor: StoryMoment?
    @State private var curating = false
    @State private var makingVideo = false

    init(eventId: String, openingPhoto: StoryOpeningPhoto? = nil) {
        self.eventId = eventId
        self.openingPhoto = openingPhoto
        _momentId = State(initialValue: openingPhoto?.asset.id ?? "start")
    }

    private var story: NightStory? { review.map { NightStory(review: $0, assets: assets, state: state) } }

    var body: some View {
        ZStack {
            DSColor.background.ignoresSafeArea()
            if let story, !story.moments.isEmpty {
                let position = story.moments.firstIndex { $0.id == momentId } ?? 0
                let moment = story.moments[position]
                storyPage(story, position: position)
                tapZones(story, position: position)
                VStack(spacing: 4) {
                    progressRail(story: story, position: position)
                    header(story: story, moment: moment)
                    Spacer()
                    footer(moment: moment)
                }
                .padding(.horizontal, DSSpacing.m)
                .padding(.vertical, DSSpacing.xs)
            } else if review == nil, let image = openingPhoto?.image {
                GeometryReader { geometry in
                    NightPhotoFrame(image: image, size: geometry.size)
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            } else {
                emptyStory
            }
        }
        .foregroundStyle(DSColor.textPrimary)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        // Full screen, like the night screen: no tab bar over the story.
        .hidesAppTabBar(active: router.selectedTab == .home)
        .task(id: eventId) { await loadStory() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, review != nil { reloadAssets() }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
            guard openingPhoto == nil || reduceMotion else { return }
            if value.translation.height > 110, abs(value.translation.width) < 80 { dismiss() }
        })
        .sheet(item: $editor) { moment in
            StoryCaptionEditor(caption: state.captions[moment.id] ?? "", suggestion: story?.suggestions[moment.id]) { caption in
                state.setCaption(caption, for: moment.id)
                stories.save(state, of: eventId)
            }
        }
        .sheet(isPresented: $curating) {
            StoryCurationGrid(assets: assets, excluded: state.excludedAssetIds) { asset in
                if state.excludedAssetIds.contains(asset.id) {
                    state.excludedAssetIds.remove(asset.id)
                } else {
                    state.excludedAssetIds.insert(asset.id)
                }
                stories.save(state, of: eventId)
            } delete: { asset in
                // The phone copy and, if it posted, the post. The grid drops it now; the
                // server delete can take a while.
                assets.removeAll { $0.id == asset.id }
                Task {
                    await stories.deletePhoto(asset.id)
                    reloadAssets()
                }
            }
        }
        .fullScreenCover(isPresented: $makingVideo) { ReelScreen(eventId: eventId) }
    }

    private func loadStory() async {
        guard review == nil, let event = nights.events.first(where: { $0.id == eventId }) else { return }
        state = stories.state(of: eventId)
        review = nights.nightReview(for: event)
        reloadAssets()
    }

    private func reloadAssets() {
        guard let review else { return }
        assets = stories.assets(of: eventId)
        let hasMoments = review.drinkCount > 0 || assets.contains { !state.excludedAssetIds.contains($0.id) }
        if state.generatedAt == nil, hasMoments {
            state.generatedAt = .now
            stories.save(state, of: eventId)
        }
    }

    private func storyPage(_ story: NightStory, position: Int) -> some View {
        let moment = story.moments[position]
        let neighbors = [position - 1, position + 1].filter { story.moments.indices.contains($0) }
            .compactMap { story.backdrop(for: story.moments[$0]) }
        return GeometryReader { geometry in
            StoryPhotoPage(story: story, moment: moment, caption: state.captions[moment.id],
                           size: geometry.size, neighbors: neighbors, openingPhoto: openingPhoto)
        }
    }

    private func tapZones(_ story: NightStory, position: Int) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Button { move(to: position - 1, in: story, from: position) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .accessibilityLabel("Previous moment")
                .frame(width: geometry.size.width * 0.32)
                Button { move(to: position + 1, in: story, from: position) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .accessibilityLabel("Next moment")
            }
            .buttonStyle(.plain)
        }
        // Clear of the rail and buttons on top and the caption button below.
        .padding(.top, StoryLayout.tapZoneTop)
        .padding(.bottom, StoryLayout.tapZoneBottom)
    }

    private func move(to position: Int, in story: NightStory, from current: Int) {
        guard story.moments.indices.contains(position), position != current else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.30)) {
            momentId = story.moments[position].id
        }
        playHaptic(.storyAdvance(bacDelta: abs(story.moments[position].bac - story.moments[current].bac)))
    }

    private func progressRail(story: NightStory, position: Int) -> some View {
        let count = story.moments.count
        return GeometryReader { geometry in
            Group {
                if count > 16 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(DSColor.accent)
                            .frame(width: geometry.size.width * CGFloat(position + 1) / CGFloat(count))
                    }
                    .frame(height: 3)
                } else {
                    HStack(spacing: 3) {
                        ForEach(0..<count, id: \.self) { segment in
                            Capsule()
                                .fill(segment == position ? DSColor.accent : .white.opacity(segment < position ? 0.8 : 0.25))
                                .frame(height: 3)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                let fraction = min(1, max(0, point.x / max(1, geometry.size.width)))
                move(to: min(count - 1, Int(fraction * CGFloat(count))), in: story, from: position)
            }
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Story progress")
        .accessibilityValue("Moment \(position + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(to: position + 1, in: story, from: position)
            case .decrement: move(to: position - 1, in: story, from: position)
            @unknown default: break
            }
        }
    }

    private func header(story: NightStory, moment: StoryMoment) -> some View {
        HStack {
            iconButton("xmark", label: "Close story") { dismiss() }
            Spacer()
            if !assets.isEmpty { iconButton("square.grid.2x2", label: "Choose photos") { curating = true } }
            // A video needs a photo (`ReelPlan`). It is made, or the saved one played.
            if story.bestPhoto != nil {
                iconButton("film", label: "Story video") { makingVideo = true }
            }
        }
    }

    private func footer(moment: StoryMoment) -> some View {
        HStack {
            Spacer()
            // The end card shows no caption.
            if moment.id != "end" { iconButton("text.bubble", label: "Edit caption") { editor = moment } }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var emptyStory: some View {
        if review == nil, nights.events.contains(where: { $0.id == eventId }) {
            ProgressView()
        } else {
            DSEmptyState(systemImage: "photo.on.rectangle", title: "No moments to show",
                         message: "Tap the camera during a night to take photos. They show up here with your BAC at that moment.") {
                if !assets.isEmpty { Button("Choose photos") { curating = true }.buttonStyle(.dsPrimary) }
                Button("Done") { dismiss() }.buttonStyle(.dsSecondary)
            }
        }
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            controlIcon(icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func controlIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .dsPictureFont(size: StoryLayout.controlIconSize, weight: .semibold)
            .frame(width: DSSize.touchTarget, height: DSSize.touchTarget)
            .background(.black.opacity(0.56), in: Circle())
    }
}

private struct StoryPhotoPage: View {
    let story: NightStory
    let moment: StoryMoment
    let caption: String?
    let size: CGSize
    let neighbors: [StoryAsset]
    let openingPhoto: StoryOpeningPhoto?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var images: [String: UIImage] = [:]

    private var targetSize: CGSize {
        CGSize(width: max(1, size.width * displayScale), height: max(1, size.height * displayScale))
    }

    private var image: UIImage? {
        guard let id = story.backdrop(for: moment)?.id else { return nil }
        return images[id] ?? (openingPhoto?.asset.id == id ? openingPhoto?.image : nil)
    }

    var body: some View {
        StoryCardView(story: story, moment: moment, image: image, caption: caption)
            .task(id: moment.id) {
                guard let asset = story.backdrop(for: moment) else { return }
                for await thumbnail in NightPhotoStore.thumbnail(for: asset.id, size: targetSize) {
                    guard !Task.isCancelled else { return }
                    let current = image
                    if let current, current.size.width * current.size.height > thumbnail.size.width * thumbnail.size.height {
                        continue
                    }
                    withAnimation(reduceMotion || current != nil ? nil : .easeOut(duration: 0.20)) {
                        images[asset.id] = thumbnail
                    }
                }
            }
            .task(id: [moment.id] + neighbors.map(\.id)) {
                let retained = Set(neighbors.map(\.id) + [story.backdrop(for: moment)?.id ?? moment.id])
                images = images.filter { retained.contains($0.key) }
                for asset in neighbors where images[asset.id] == nil {
                    for await thumbnail in NightPhotoStore.thumbnail(for: asset.id, size: targetSize) {
                        guard !Task.isCancelled else { return }
                        images[asset.id] = thumbnail
                    }
                }
            }
    }
}

private struct StoryCaptionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State var caption: String
    @State var suggestion: String?
    let save: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Write a caption", text: $caption)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onChange(of: caption) { _, text in
                        if text.count > 90 { caption = String(text.prefix(90)) }
                    }
                Text("\(caption.count)/90").font(.caption).foregroundStyle(DSColor.textSecondary)
                if let suggestion {
                    HStack(alignment: .top) {
                        Button {
                            caption = String(suggestion.prefix(90))
                            self.suggestion = nil
                        } label: {
                            Label(suggestion, systemImage: "sparkle").multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Button { self.suggestion = nil } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Dismiss suggestion")
                    }
                    .font(.subheadline)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Caption")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(caption)
                        dismiss()
                    }
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}

private struct StoryCurationGrid: View {
    let assets: [StoryAsset]
    let excluded: Set<String>
    let toggle: (StoryAsset) -> Void
    let delete: (StoryAsset) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(assets) { asset in
                        Button { toggle(asset) } label: {
                            StoryThumbnail(asset: asset, included: !excluded.contains(asset.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(excluded.contains(asset.id) ? "Include" : "Remove") photo at \(NightReview.time(asset.timestamp))")
                        .contextMenu {
                            Button("Delete photo", systemImage: "trash", role: .destructive) { delete(asset) }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Story photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct StoryThumbnail: View {
    let asset: StoryAsset
    let included: Bool
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                DSColor.surface
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .opacity(included ? 1 : 0.35)
                }
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(included ? DSColor.accent : .white)
                    .padding(DSSpacing.xs)
            }
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.inner))
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: asset.id) {
            for await thumbnail in NightPhotoStore.thumbnail(for: asset.id, size: CGSize(width: 260, height: 260)) {
                guard !Task.isCancelled else { return }
                image = thumbnail
            }
        }
    }
}

extension StoryLayout {
    /// Where taps move the story: below the rail and buttons, above the caption button.
    static let tapZoneTop: CGFloat = 84
    static let tapZoneBottom: CGFloat = 55
    static let controlIconSize: CGFloat = 16
}
