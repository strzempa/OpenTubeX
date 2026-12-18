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
    private var channelUploads: [Video]?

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
            if video.isLive {
                // A stream on now plays only from its HLS manifest. Its separate streams have no length, and the
                // player built from them crashed (YouTube returns no manifest for streams made for kids).
                guard permissions.seesLive, let manifest = info.hlsManifest else {
                    DiagnosticLog.shared.log("Video \(video.id) is live without an HLS manifest")
                    state = .failed(String(localized: "This live stream can't be played here."))
                    return
                }
                item = AVPlayerItem(url: manifest)
            } else {
                do {
                    let loader = try StreamLoader(formats: info.formats)
                    self.loader = loader
                    heights = loader.heights
                    item = AVPlayerItem(asset: loader.makeAsset())
                } catch {
                    // A stream that just ended isn't live anymore, but until YouTube turns it into a video it plays
                    // only from its HLS manifest.
                    guard let manifest = info.hlsManifest else { throw error }
                    DiagnosticLog.shared.log("Video \(video.id) has no separate streams, playing its HLS manifest")
                    item = AVPlayerItem(url: manifest)
                }
            }
            item.externalMetadata = metadata(description: info.description)
            let player = AVPlayer(playerItem: item)
            self.player = player
            if !video.isLive, let entry = library.historyEntry(for: video.id), !entry.isFinished, entry.position > 5 {
                await player.seek(to: CMTime(seconds: entry.position, preferredTimescale: 600))
            }
            #if DEBUG
            // `-startAt <seconds>` starts the `-autoplay` video there, for testing the end of long videos without the remote.
            let startAt = UserDefaults.standard.double(forKey: "startAt")
            if startAt > 0, video.id == UserDefaults.standard.string(forKey: "autoplay") { await player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
            // `-mute YES` plays without sound, for testing on a computer people are near.
            player.isMuted = UserDefaults.standard.bool(forKey: "mute")
            #endif
            observe(player)
            applyQuality()
            state = .ready(player)
            player.play()
        } catch {
            DiagnosticLog.shared.log("Video \(video.id) couldn't play: \(error)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Plays the video again from its first second, for a video that resumed where it was left.
    func startOver() {
        guard let player, !video.isLive else { return }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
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

    /// The video to play after this one: the channel's next older upload not yet watched to the end,
    /// or its newest unwatched one when this was the oldest. Nil without one.
    func nextVideo() async -> Video? {
        guard let channelId = video.channelId else { return nil }
        let next = Self.next(after: video.id, in: await uploads()) { candidate in
            isPlayable(candidate) && library.historyEntry(for: candidate.id)?.isFinished != true
        }
        guard var next else { return nil }
        if !AppSettings.translatesYouTube, let title = await OriginalTitles.shared.title(for: next.id) { next.title = title }
        next.channelId = next.channelId ?? channelId
        next.channelName = next.channelName ?? video.channelName
        return next
    }

    /// Once every video the channel lists is watched to the end, marks them all unwatched, so a child's channel
    /// starts over instead of running out: they come back to the top of Subscriptions and autoplay goes on.
    func startChannelOverIfWatched() async {
        let listed = await uploads().filter(isPlayable)
        guard Self.allWatched(listed, isFinished: { library.historyEntry(for: $0.id)?.isFinished == true }) else { return }
        library.markUnwatched(Set(listed.map(\.id)))
        DiagnosticLog.shared.log("Marked \(listed.count) videos of channel \(video.channelId ?? "?") unwatched after all were watched")
    }

    nonisolated static func allWatched(_ videos: [Video], isFinished: (Video) -> Bool) -> Bool {
        !videos.isEmpty && videos.allSatisfy(isFinished)
    }

    /// The channel's newest uploads, the list its page shows, or its feed when that fails. Loaded once per video.
    private func uploads() async -> [Video] {
        if let channelUploads { return channelUploads }
        guard let channelId = video.channelId else { return [] }
        var uploads = (try? InnerTubeParsing.videos(await YouTubeClient.shared.channelVideos(channelId: channelId)).items) ?? []
        if uploads.isEmpty {
            uploads = (try? await YouTubeClient.shared.channelFeed(channelId: channelId).videos) ?? []
        }
        if !uploads.isEmpty { channelUploads = uploads }
        return uploads
    }

    private func isPlayable(_ video: Video) -> Bool {
        !video.isLive && (permissions.seesShorts || video.isShort != true)
    }

    /// Uploads come newest first, so the next episode is the following one; past the end, the newest wins.
    nonisolated static func next(after id: String, in uploads: [Video], where playable: (Video) -> Bool) -> Video? {
        let candidates = uploads.filter { $0.id != id }
        guard let index = uploads.firstIndex(where: { $0.id == id }) else { return candidates.first(where: playable) }
        let older = uploads[(index + 1)...].filter { $0.id != id }
        return older.first(where: playable) ?? candidates.first(where: playable)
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
            print("[playback] at \(Int(time.seconds))s, buffered to \(Int(buffered))s, rate \(player.rate), muted \(player.isMuted), \(player.timeControlStatus.rawValue), waiting: \(player.reasonForWaitingToPlay?.rawValue ?? "-"), error: \(item?.error?.localizedDescription ?? "none")")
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
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: PlaybackRouter
    @AppStorage(PlayerView.closeWhenFinishedKey) private var closeWhenFinished = true
    @State private var upNext: Video?
    private let profileId: String

    init(video: Video, library: LibraryStore, permissions: Permissions, profileId: String) {
        _model = StateObject(wrappedValue: PlaybackModel(video: video, library: library, permissions: permissions))
        self.profileId = profileId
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
        // At the top, clear of the transport bar the system player shows when a video ends.
        .overlay(alignment: .topLeading) {
            if let upNext {
                Label(String(localized: "Up next: \(upNext.title)"), systemImage: "forward.end.fill")
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: 1400, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 16)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(80)
            }
        }
        .onChange(of: model.finished) { _, finished in
            guard finished else { return }
            Task { await finish() }
        }
    }
}

extension PlayerView {
    /// Plays the channel's next video when the profile wants that, else closes if set to.
    private func finish() async {
        let profile = app.profile(profileId)
        if profile?.kind == .child { await model.startChannelOverIfWatched() }
        if profile?.playsNextVideo == true, let next = await model.nextVideo() {
            upNext = next
            try? await Task.sleep(for: .seconds(2))
            router.playing = next
            return
        }
        if closeWhenFinished { dismiss() }
    }
}

private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let model: PlaybackModel

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.transportBarCustomMenuItems = menuItems()
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.transportBarCustomMenuItems = menuItems()
    }

    private func menuItems() -> [UIMenuElement] {
        model.video.isLive ? [qualityMenu()] : [startOverAction(), qualityMenu()]
    }

    private func startOverAction() -> UIAction {
        UIAction(title: String(localized: "Start Over"), image: UIImage(systemName: "backward.end.fill")) { _ in
            model.startOver()
        }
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
