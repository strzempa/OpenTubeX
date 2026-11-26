import Foundation

/// Video lengths for lists that don't include them, like channel RSS feeds.
///
/// Lengths are looked up only for videos on screen, a few at a time, and kept on disk since they never change.
actor DurationStore {
    static let shared = DurationStore()

    static let concurrentLookups = 4
    static let maximumEntries = 5_000

    private let fileURL: URL
    private let lookup: @Sendable (String) async throws -> Double?
    private var durations: [String: Double] = [:]
    private var order: [String] = []
    private var inFlight: [String: Task<Double?, Never>] = [:]
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var pendingSave: Task<Void, Never>?
    private var loaded = false

    init(fileURL: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("durations.v1.json"),
         lookup: @escaping @Sendable (String) async throws -> Double? = { try await YouTubeClient.shared.videoLength(videoId: $0) }) {
        self.fileURL = fileURL
        self.lookup = lookup
    }

    /// The video's length in seconds, or nil when YouTube doesn't say (live streams, errors).
    func duration(of videoId: String) async -> Double? {
        loadIfNeeded()
        if let known = durations[videoId] { return known }
        if let task = inFlight[videoId] { return await task.value }
        let task = Task { await self.fetch(videoId) }
        inFlight[videoId] = task
        let result = await task.value
        inFlight[videoId] = nil
        return result
    }

    private func fetch(_ videoId: String) async -> Double? {
        await acquire()
        defer { release() }
        guard let seconds = try? await lookup(videoId), seconds > 0 else { return nil }
        store(videoId, seconds)
        return seconds
    }

    private func acquire() async {
        if running < Self.concurrentLookups {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }

    private func store(_ videoId: String, _ seconds: Double) {
        if durations[videoId] == nil { order.append(videoId) }
        durations[videoId] = seconds
        if order.count > Self.maximumEntries {
            for id in order.prefix(order.count - Self.maximumEntries) { durations[id] = nil }
            order.removeFirst(order.count - Self.maximumEntries)
        }
        scheduleSave()
    }

    // MARK: Storage

    private struct File: Codable {
        var order: [String]
        var durations: [String: Double]
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL), let file = try? JSONDecoder().decode(File.self, from: data) else { return }
        durations = file.durations
        order = file.order.filter { file.durations[$0] != nil }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(File(order: order, durations: durations)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
