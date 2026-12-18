import Foundation

/// The newest uploads of every subscribed channel, from their RSS feeds.
@MainActor
final class FeedModel: ObservableObject {
    static let maximumVideos = 400
    private static let concurrentRequests = 8

    @Published private(set) var videos: [Video] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var failedChannels = 0
    /// Channels whose feed failed and whose videos came from their channel page instead.
    @Published private(set) var channelsFromPages = 0
    /// Streams on now from subscribed channels. Feeds don't say what's live, so this comes from the Live tabs
    /// of the channels that have one, after each refresh.
    @Published private(set) var liveNow: [Video] = []
    /// Off for profiles that don't see streams, so their refresh doesn't ask for the Live tabs.
    var loadsLive = true

    private let cacheURL: URL
    private var refreshTask: Task<Void, Never>?

    private struct Cache: Codable {
        var videos: [Video]
        var updated: Date
    }

    init(profileId: String) {
        cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("feed.\(profileId).v1.json")
        if let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            videos = cache.videos
            lastUpdated = cache.updated
        }
    }

    /// Whether the cached feed is old enough to refresh on its own.
    var isStale: Bool {
        guard let lastUpdated else { return true }
        return Date().timeIntervalSince(lastUpdated) > 15 * 60
    }

    func refresh(_ library: LibraryStore) {
        refreshTask?.cancel()
        let channels = library.subscriptions
        let subscribed = Set(channels.map(\.id))
        // Drop videos of channels the user unsubscribed from right away.
        videos.removeAll { video in video.channelId.map { !subscribed.contains($0) } ?? false }
        liveNow.removeAll { video in video.channelId.map { !subscribed.contains($0) } ?? false }
        guard !channels.isEmpty else {
            videos = []
            liveNow = []
            lastUpdated = nil
            return
        }
        isRefreshing = true
        let previous = videos
        refreshTask = Task {
            var results: [ChannelResult] = []
            await withTaskGroup(of: ChannelResult.self) { group in
                var iterator = channels.makeIterator()
                func next() -> Bool {
                    guard let channel = iterator.next() else { return false }
                    group.addTask { await Self.load(channel) }
                    return true
                }
                for _ in 0..<Self.concurrentRequests where next() {}
                while let result = await group.next() {
                    results.append(result)
                    _ = next()
                }
            }
            guard !Task.isCancelled else { return }
            for channel in results.compactMap(\.channel) { library.refresh(channel) }
            Self.logProblems(results)
            videos = Self.merge(results, keeping: previous)
            failedChannels = results.filter { $0.videos == nil }.count
            channelsFromPages = results.filter { $0.feedError != nil && $0.videos != nil }.count
            lastUpdated = Date()
            isRefreshing = false
            save()
            guard loadsLive else {
                liveNow = []
                return
            }
            let live = await Self.loadLiveNow(channels)
            guard !Task.isCancelled else { return }
            liveNow = live
        }
    }

    // MARK: Live now

    /// When each channel was last found without a Live tab, shared by every profile. Without one YouTube answers
    /// with the whole home tab, so such channels are asked again only once a week.
    private static let noLiveTabKey = "feed.noLiveTab.v1"
    private static let noLiveTabRecheck: TimeInterval = 7 * 86400

    nonisolated private static func loadLiveNow(_ channels: [Channel]) async -> [Video] {
        let now = Date()
        var noLiveTab = (UserDefaults.standard.dictionary(forKey: noLiveTabKey) as? [String: Double]) ?? [:]
        let candidates = channels.filter { channel in
            guard let checked = noLiveTab[channel.id] else { return true }
            return now.timeIntervalSince1970 - checked > noLiveTabRecheck
        }
        var results: [String: [Video]] = [:]
        await withTaskGroup(of: (String, [Video]?).self) { group in
            var iterator = candidates.makeIterator()
            func next() -> Bool {
                guard let channel = iterator.next() else { return false }
                group.addTask { (channel.id, await liveStreams(of: channel)) }
                return true
            }
            for _ in 0..<concurrentRequests where next() {}
            while let (channelId, videos) = await group.next() {
                if let videos {
                    results[channelId] = videos
                    noLiveTab[channelId] = nil
                } else {
                    noLiveTab[channelId] = now.timeIntervalSince1970
                }
                _ = next()
            }
        }
        UserDefaults.standard.set(noLiveTab, forKey: noLiveTabKey)
        // In the order of the subscriptions, so the row doesn't reshuffle on every refresh.
        return channels.flatMap { results[$0.id] ?? [] }
    }

    /// The channel's streams on now; nil when it has no Live tab, empty when nothing is on or it couldn't be read.
    nonisolated private static func liveStreams(of channel: Channel) async -> [Video]? {
        guard let json = try? await YouTubeClient.shared.channelStreams(channelId: channel.id) else { return [] }
        guard InnerTubeParsing.channelTabs(json).selected == "streams" else { return nil }
        return InnerTubeParsing.videos(json).items.filter(\.isLive).map { item in
            var video = item
            video.channelId = video.channelId ?? channel.id
            video.channelName = video.channelName ?? channel.name
            return video
        }
    }

    struct ChannelResult {
        var channelId: String
        var channel: Channel?
        /// Nil when neither the feed nor the channel page could be read.
        var videos: [Video]?
        /// Why the feed failed, when it did.
        var feedError: String?
        var channelPageError: String?
    }

    /// The channel's feed, or its Videos tab when the feed fails. YouTube's feeds sometimes answer with errors
    /// for a while even though the channel pages work.
    nonisolated private static func load(_ channel: Channel) async -> ChannelResult {
        var result = ChannelResult(channelId: channel.id)
        do {
            let feed = try await YouTubeClient.shared.channelFeed(channelId: channel.id)
            result.channel = feed.channel
            // An empty feed is more likely a page that isn't the feed than a channel without uploads.
            if !feed.videos.isEmpty {
                result.videos = feed.videos
                return result
            }
            result.feedError = "no videos"
        } catch {
            result.feedError = describe(error)
        }
        do {
            let page = try await YouTubeClient.shared.channelUploads(channelId: channel.id)
            result.channel = page.channel
            result.videos = page.videos
        } catch {
            result.channelPageError = describe(error)
        }
        return result
    }

    /// The newest videos first. A channel that couldn't be read keeps the videos it had, so a failed refresh
    /// doesn't empty the feed.
    nonisolated static func merge(_ results: [ChannelResult], keeping previous: [Video]) -> [Video] {
        let unread = Set(results.filter { $0.videos == nil }.map(\.channelId))
        let kept = previous.filter { video in video.channelId.map(unread.contains) ?? false }
        var seen = Set<String>()
        return (results.flatMap { $0.videos ?? [] } + kept)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
            .prefix(maximumVideos)
            .map { $0 }
    }

    nonisolated private static func logProblems(_ results: [ChannelResult]) {
        let feedErrors = results.compactMap(\.feedError)
        guard !feedErrors.isEmpty else { return }
        let fromPages = results.filter { $0.feedError != nil && $0.videos != nil }.count
        var message = "\(feedErrors.count) of \(results.count) channel feeds failed (\(summary(feedErrors))); "
            + "\(fromPages) loaded from channel pages instead"
        let pageErrors = results.compactMap(\.channelPageError)
        if !pageErrors.isEmpty { message += ", \(pageErrors.count) not at all (\(summary(pageErrors)))" }
        DiagnosticLog.shared.log(message)
    }

    /// "HTTP 404 ×12, URLError -1001 ×2"
    nonisolated private static func summary(_ errors: [String]) -> String {
        var counts: [String: Int] = [:]
        for error in errors { counts[error, default: 0] += 1 }
        return counts.sorted { $0.value > $1.value }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
    }

    nonisolated private static func describe(_ error: Error) -> String {
        if let error = error as? YouTubeClient.ClientError, case .http(let status) = error { return "HTTP \(status)" }
        if let error = error as? URLError { return "URLError \(error.code.rawValue)" }
        return String(describing: error)
    }

    func erase() {
        refreshTask?.cancel()
        videos = []
        liveNow = []
        lastUpdated = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func save() {
        guard let lastUpdated, let data = try? JSONEncoder().encode(Cache(videos: videos, updated: lastUpdated)) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
