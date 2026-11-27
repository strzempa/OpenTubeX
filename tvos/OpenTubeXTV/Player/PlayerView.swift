import AVKit
import SwiftUI

/// Loads a video's streams and keeps the watch history up to date while it plays.
@MainActor
final class PlaybackModel: ObservableObject {
    enum State {
        case loading
        case ready(AVPlayer)
        case failed(String)
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var heights: [Int] = []
    /// Set when the video played to its end.
    @Published private(set) var finished = false
    @Published var maximumHeight: Int? {
        didSet { applyQuality() }
    }

    private(set) var video: Video
    private let library: LibraryStore
    private let permissions: Permissions
    private var loader: StreamLoader?
    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    init(video: Video, library: LibraryStore, permissions: Permissions) {
        self.video = video
        self.library = library
        self.permissions = permissions
    }

    func load() async {
        guard case .loading = state, player == nil else { return }
        do {
            let info = try await YouTubeClient.shared.player(videoId: video.id)
            merge(info.video)
            // Checked against the channel YouTube reports for the video, not the list it came from.
            guard permissions.allows(channelId: info.video.channelId, subscribed: library.subscribedIds) else {
                state = .failed(String(localized: "This video isn't from a channel in this profile's subscriptions."))
                return
            }
            let item: AVPlayerItem
            if video.isLive, let manifest = info.hlsManifest {
                item = AVPlayerItem(url: manifest)
            } else {
                let loader = try StreamLoader(formats: info.formats)
                self.loader = loader
                heights = loader.heights
                item = AVPlayerItem(asset: loader.makeAsset())
            }
            item.externalMetadata = metadata(description: info.description)
            let player = AVPlayer(playerItem: item)
            self.player = player
            if !video.isLive, let entry = library.historyEntry(for: video.id), !entry.isFinished, entry.position > 5 {
                await player.seek(to: CMTime(seconds: entry.position, preferredTimescale: 600))
            }
            #if DEBUG
            // `-startAt <seconds>` starts playback there, for testing the end of long videos without the remote.
            let startAt = UserDefaults.standard.double(forKey: "startAt")
            if startAt > 0 { await player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
            #endif
            observe(player)
            applyQuality()
            state = .ready(player)
            player.play()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        saveProgress()
        library.saveHistoryNow()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player?.pause()
    }

    private func merge(_ details: Video) {
        if !details.title.isEmpty { video.title = details.title }
        video.channelId = details.channelId ?? video.channelId
        video.channelName = details.channelName ?? video.channelName
        video.duration = details.duration ?? video.duration
        video.isLive = details.isLive
    }

    private func observe(_ player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { [weak self] time in
            #if DEBUG
            let item = player.currentItem
            let buffered = item?.loadedTimeRanges.last.map { CMTimeRangeGetEnd($0.timeRangeValue).seconds } ?? 0
            print("[playback] at \(Int(time.seconds))s, buffered to \(Int(buffered))s, rate \(player.rate), \(player.timeControlStatus.rawValue), waiting: \(player.reasonForWaitingToPlay?.rawValue ?? "-"), error: \(item?.error?.localizedDescription ?? "none")")
            for event in item?.errorLog()?.events.suffix(3) ?? [] {
                print("[playback] error log: \(event.errorStatusCode) \(event.errorDomain) \(event.errorComment ?? "") \(event.uri?.prefix(80) ?? "")")
            }
            #endif
            MainActor.assumeIsolated { self?.saveProgress() }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let duration = self.video.duration {
                    self.library.recordProgress(self.video, position: duration, duration: duration)
                }
                self.finished = true
            }
        }
    }

    private func saveProgress() {
        guard let player, !video.isLive else { return }
        let position = player.currentTime().seconds
        guard position.isFinite, position > 0 else { return }
        let duration = player.currentItem?.duration.seconds
        library.recordProgress(video, position: position, duration: duration?.isFinite == true ? duration : nil)
    }

    private func applyQuality() {
        guard let item = player?.currentItem else { return }
        if let maximumHeight {
            item.preferredMaximumResolution = CGSize(width: maximumHeight * 16 / 9, height: maximumHeight)
        } else {
            item.preferredMaximumResolution = .zero
        }
    }

    private func metadata(description: String) -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item.copy() as! AVMetadataItem
        }
        var items = [item(.commonIdentifierTitle, video.title)]
        if let channel = video.channelName { items.append(item(.iTunesMetadataTrackSubTitle, channel)) }
        if !description.isEmpty { items.append(item(.commonIdentifierDescription, description)) }
        return items
    }
}

/// Full-screen playback with the system player controls.
struct PlayerView: View {
    /// Whether the player closes when the video ends, so the next thing on screen is the list it came from.
    static let closeWhenFinishedKey = "player.closeWhenFinished"

    @StateObject private var model: PlaybackModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlayerView.closeWhenFinishedKey) private var closeWhenFinished = true

    init(video: Video, library: LibraryStore, permissions: Permissions) {
        _model = StateObject(wrappedValue: PlaybackModel(video: video, library: library, permissions: permissions))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.state {
            case .loading:
                ProgressView(String(localized: "Loading video…"))
            case .ready(let player):
                SystemPlayer(player: player, model: model)
                    .ignoresSafeArea()
            case .failed(let message):
                VStack(spacing: 30) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 80))
                        .accessibilityHidden(true)
                    Text("This video can't be played").font(.title2)
                    Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        dismiss()
                    } label: {
                        Label("Back", systemImage: "chevron.backward")
                    }
                }
                .padding(80)
            }
        }
        .task { await model.load() }
        .onDisappear { model.stop() }
        .onChange(of: model.finished) { _, finished in
            if finished && closeWhenFinished { dismiss() }
        }
    }
}

private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let model: PlaybackModel

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.transportBarCustomMenuItems = [qualityMenu()]
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.transportBarCustomMenuItems = [qualityMenu()]
    }

    private func qualityMenu() -> UIMenu {
        guard !model.heights.isEmpty else { return UIMenu(title: "", children: []) }
        let automatic = UIAction(title: String(localized: "Auto"), state: model.maximumHeight == nil ? .on : .off) { _ in
            model.maximumHeight = nil
        }
        let fixed = model.heights.map { height in
            UIAction(title: "\(height)p", state: model.maximumHeight == height ? .on : .off) { _ in
                model.maximumHeight = height
            }
        }
        return UIMenu(title: String(localized: "Quality"), image: UIImage(systemName: "slider.horizontal.3"),
                      options: .singleSelection, children: [automatic] + fixed)
    }
}
