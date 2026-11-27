import Foundation

/// Recommendations without an account: the videos YouTube suggests next to the ones watched last,
/// mixed so each recent video contributes, without anything already in the history.
@MainActor
final class RecommendationsModel: ObservableObject {
    /// How many recent videos the recommendations start from.
    static let seedCount = 6
    static let maximumVideos = 60

    @Published private(set) var videos: [Video] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    private(set) var lastUpdated: Date?

    private let related: (String) async throws -> [Video]

    init(related: @escaping (String) async throws -> [Video] = { try await YouTubeClient.shared.related(videoId: $0) }) {
        self.related = related
    }

    var isStale: Bool {
        guard let lastUpdated else { return true }
        return Date().timeIntervalSince(lastUpdated) > 60 * 60
    }

    /// Starts from the most recently watched videos, or from the newest subscriptions without a history.
    func refresh(history: [HistoryEntry], feed: [Video]) async {
        let seeds = Array((history.isEmpty ? feed : history.map(\.video)).prefix(Self.seedCount)).map(\.id)
        guard !seeds.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let related = related
        let lists = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask { (index, (try? await related(seed)) ?? []) }
            }
            var lists = Array(repeating: [Video](), count: seeds.count)
            for await (index, videos) in group { lists[index] = videos }
            return lists
        }
        let next = Self.mix(lists, excluding: Set(history.map(\.id)).union(seeds))
        failed = next.isEmpty
        if !next.isEmpty {
            videos = next
            lastUpdated = Date()
        }
    }

    /// Takes one video from each list in turn, skipping repeats and excluded videos.
    nonisolated static func mix(_ lists: [[Video]], excluding excluded: Set<String>) -> [Video] {
        var seen = excluded
        var result: [Video] = []
        var position = 0
        while result.count < maximumVideos, lists.contains(where: { $0.count > position }) {
            for list in lists where list.count > position && result.count < maximumVideos {
                let video = list[position]
                if seen.insert(video.id).inserted { result.append(video) }
            }
            position += 1
        }
        return result
    }
}
