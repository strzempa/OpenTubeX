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
        guard !channels.isEmpty else {
            videos = []
            lastUpdated = nil
            return
        }
        isRefreshing = true
        refreshTask = Task {
            var collected: [Video] = []
            var failed = 0
            var discovered: [Channel] = []
            await withTaskGroup(of: (Channel?, [Video]?).self) { group in
                var iterator = channels.makeIterator()
                func next() -> Bool {
                    guard let channel = iterator.next() else { return false }
                    group.addTask {
                        let feed = try? await YouTubeClient.shared.channelFeed(channelId: channel.id)
                        return (feed?.channel, feed?.videos)
                    }
                    return true
                }
                for _ in 0..<Self.concurrentRequests where next() {}
                while let (channel, result) = await group.next() {
                    if let result { collected += result } else { failed += 1 }
                    if let channel { discovered.append(channel) }
                    _ = next()
                }
            }
            guard !Task.isCancelled else { return }
            for channel in discovered { library.refresh(channel) }
            var seen = Set<String>()
            videos = collected
                .filter { seen.insert($0.id).inserted }
                .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
                .prefix(Self.maximumVideos)
                .map { $0 }
            failedChannels = failed
            lastUpdated = Date()
            isRefreshing = false
            save()
        }
    }

    func erase() {
        refreshTask?.cancel()
        videos = []
        lastUpdated = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func save() {
        guard let lastUpdated, let data = try? JSONEncoder().encode(Cache(videos: videos, updated: lastUpdated)) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
