import AVKit
import SwiftUI

/// A night's video from plain values: being made over its photo, ready to play and share,
/// failed, or with nothing to make it from.
struct ReelContent: View {
    enum State {
        case making(poster: UIImage?, progress: Double), ready(URL), failed(String), empty(String)
    }

    struct Actions {
        /// `close` is Done, and Cancel while the video is being made.
        var share = {}, retry = {}, close = {}
    }

    let state: State
    var actions = Actions()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: DSSpacing.m) {
            switch state {
            case .making(_, let progress):
                Spacer()
                Text("Making your video").dsText(.title)
                ProgressView(value: progress).tint(DSColor.accent)
                Spacer()
            case .ready(let url):
                ReelPlayer(url: url, autoplay: !reduceMotion).aspectRatio(ReelPlan.canvas, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)).frame(maxHeight: .infinity)
                Button("Share video", systemImage: "square.and.arrow.up", action: actions.share).buttonStyle(.dsPrimary)
            case .failed(let message):
                DSEmptyState(systemImage: "exclamationmark.triangle", title: "Couldn't make your video", message: message)
                    .frame(maxHeight: .infinity)
                Button("Try again", action: actions.retry).buttonStyle(.dsPrimary)
            case .empty(let message):
                DSEmptyState(systemImage: "film", title: message).frame(maxHeight: .infinity)
            }
            Button(isMaking ? "Cancel" : "Done", action: actions.close).buttonStyle(.dsSecondary)
        }
        .foregroundStyle(DSColor.textPrimary)
        .padding(DSSpacing.l)
        .background {
            ZStack {
                DSColor.background
                if case .making(let poster?, _) = state { Image(uiImage: poster).resizable().scaledToFill().overlay(DSColor.scrim) }
            }
            .ignoresSafeArea()
        }
    }

    private var isMaking: Bool { if case .making = state { true } else { false } }
}

/// The video on a loop, playing at once unless Reduce Motion is on: then it waits on its first
/// frame for the play button.
private struct ReelPlayer: View {
    let url: URL
    let autoplay: Bool
    @State private var loop: (player: AVQueuePlayer, looper: AVPlayerLooper)?

    var body: some View {
        VideoPlayer(player: loop?.player)
            .task(id: url) {
                let player = AVQueuePlayer()
                loop = (player, AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)))
                if autoplay { player.play() }
            }
            .onDisappear { loop?.player.pause() }
    }
}
